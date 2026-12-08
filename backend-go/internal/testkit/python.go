//go:build integration

package testkit

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"testing"
	"time"
)

func RunPythonSchemaMigrations(t *testing.T, databaseURL string) {
	t.Helper()
	code := `
import os
from pipeline.database.connections import create_mysql_engine
from pipeline.database.migrations import upgrade_schema

engine = create_mysql_engine(os.environ["DATABASE_URL"])
try:
    with engine.begin() as connection:
        upgrade_schema(connection)
finally:
    engine.dispose()
`
	runPythonBackendCode(t, code, map[string]string{"DATABASE_URL": databaseURL})
}

func RunPythonBackendSync(
	t *testing.T,
	databaseURL, qdrantHost string,
	qdrantHTTPPort, qdrantGRPCPort int,
	collection, corpusDirectory, embeddingBaseURL string,
) {
	t.Helper()
	code := `
import os
from pathlib import Path
import pipeline.backend_sync as backend_sync

# Testcontainers has already provisioned the isolated DB and account; exercise the
# Python migration, corpus, embedding, and Qdrant sync paths without admin grants.
backend_sync.provision_database = lambda *args: None
backend_sync.run_backend_sync(Path(os.environ["BACKEND_SYNC_INPUT"]))
`
	values := map[string]string{
		"DATABASE_URL":          databaseURL,
		"DATABASE_ADMIN_URL":    databaseURL,
		"DATABASE_USER_HOST":    "%",
		"APP_ENV":               "production",
		"SEED_CONTENT":          "true",
		"EMBED_PROVIDER":        "openai",
		"EMBED_BASE_URL":        embeddingBaseURL,
		"EMBED_API_KEY":         "integration-test-key",
		"EMBED_MODEL":           "integration-test-model",
		"EMBED_DIM":             "3",
		"EMBED_SEND_DIMENSIONS": "true",
		"EMBED_INPUT_TYPE_MODE": "field",
		"QDRANT_HOST":           qdrantHost,
		"QDRANT_HTTP_PORT":      itoa(qdrantHTTPPort),
		"QDRANT_GRPC_PORT":      itoa(qdrantGRPCPort),
		"QDRANT_COLLECTION":     collection,
		"BACKEND_SYNC_INPUT":    corpusDirectory,
	}
	runPythonBackendCode(t, code, values)
}

type QdrantFixture struct {
	Title    string    `json:"title"`
	Version  string    `json:"version"`
	Language string    `json:"language"`
	DocType  string    `json:"doc_type"`
	Text     string    `json:"text"`
	Dense    []float32 `json:"dense"`
}

func RunPythonQdrantFixture(
	t *testing.T,
	qdrantHost string,
	qdrantHTTPPort, qdrantGRPCPort int,
	collection string,
	dimension int,
	fixtures []QdrantFixture,
) {
	t.Helper()
	encodedFixtures, err := json.Marshal(fixtures)
	if err != nil {
		t.Fatalf("encode Qdrant integration fixtures: %v", err)
	}
	code := `
import json
import os
from pipeline.corpus_compat import IndexedChunk, chunk_document, parse_document
from pipeline.qdrant_index import QdrantIndex

index = QdrantIndex.from_environment()
try:
    index.ensure()
    for fixture in json.loads(os.environ["QDRANT_FIXTURES"]):
        source = (
            f"---\ntitle: {fixture['title']}\nversion: {fixture['version']}\n"
            f"language: {fixture['language']}\ndoc_type: {fixture['doc_type']}\n---\n"
            f"{fixture['text']}"
        )
        document = parse_document(source)
        pieces = chunk_document(document)
        if len(pieces) != 1:
            raise ValueError("integration fixture must contain one passage")
        piece = pieces[0]
        chunk = IndexedChunk(
            id=piece.id,
            document_id=document.id,
            title=document.title,
            version=document.version,
            language=document.language,
            doc_type=document.doc_type,
            text=piece.text,
            dense=fixture["dense"],
        )
        index.upsert_document(document, [chunk])
finally:
    index.close()
`
	values := map[string]string{
		"EMBED_DIM":         itoa(dimension),
		"QDRANT_HOST":       qdrantHost,
		"QDRANT_HTTP_PORT":  itoa(qdrantHTTPPort),
		"QDRANT_GRPC_PORT":  itoa(qdrantGRPCPort),
		"QDRANT_COLLECTION": collection,
		"QDRANT_FIXTURES":   string(encodedFixtures),
	}
	runPythonBackendCode(t, code, values)
}

func RunPythonDeleteDocument(
	t *testing.T,
	qdrantHost string,
	qdrantHTTPPort, qdrantGRPCPort int,
	collection, documentID string,
	dimension int,
) {
	t.Helper()
	code := `
import os
from pipeline.qdrant_index import QdrantIndex

index = QdrantIndex.from_environment()
try:
    index.delete_document(os.environ["QDRANT_DOCUMENT_ID"])
finally:
    index.close()
`
	values := map[string]string{
		"EMBED_DIM":          itoa(dimension),
		"QDRANT_HOST":        qdrantHost,
		"QDRANT_HTTP_PORT":   itoa(qdrantHTTPPort),
		"QDRANT_GRPC_PORT":   itoa(qdrantGRPCPort),
		"QDRANT_COLLECTION":  collection,
		"QDRANT_DOCUMENT_ID": documentID,
	}
	runPythonBackendCode(t, code, values)
}

func runPythonBackendCode(t *testing.T, code string, values map[string]string) {
	t.Helper()
	_, filename, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("locate Python project for integration setup")
	}
	pipelineDirectory := filepath.Clean(filepath.Join(filepath.Dir(filename), "../../../data-pipeline"))
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	args := []string{
		"run", "--no-project",
		"--with", "sqlalchemy",
		"--with", "alembic",
		"--with", "pymysql",
		"--with", "qdrant-client",
		"--with", "openai",
		"python", "-c", code,
	}
	command := exec.CommandContext(ctx, "uv", args...)
	command.Dir = pipelineDirectory
	command.Env = replaceEnvironment(os.Environ(), values)
	output, err := command.CombinedOutput()
	if err != nil {
		t.Fatalf("Python backend integration setup failed: %v\n%s", err, output)
	}
}

func replaceEnvironment(environment []string, replacements map[string]string) []string {
	result := make([]string, 0, len(environment)+len(replacements))
	for _, entry := range environment {
		key, _, _ := strings.Cut(entry, "=")
		if _, replace := replacements[key]; !replace {
			result = append(result, entry)
		}
	}
	for key, value := range replacements {
		result = append(result, key+"="+value)
	}
	return result
}

func itoa(value int) string {
	return strconv.Itoa(value)
}
