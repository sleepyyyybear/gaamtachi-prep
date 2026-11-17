// Package seed holds the starter knowledge for the Advisor, compiled into the program so a new
// installation has something to answer from the first time `advisor initdb` runs.
//
// The files in content/ are the source: edit them, and the next `advisor seed` (or initdb) loads
// the change (same loader as `advisor ingest`, so unchanged files are skipped and a changed file
// replaces its old passages). SOURCES.md says where each file came from.
//
// These are team notes written from public pages, NOT reviewed clinical text. Every file's
// `source` header says so, and the Advisor's citations show the title and version ("seed-1").
// Production installations load them only when SEED_CONTENT=true, after a clinician has read them.
package seed

import (
	"embed"

	"github.com/gaamtachi/advisor/internal/corpus"
)

//go:embed content/*.md
var files embed.FS

// Docs returns the compiled-in documents, parsed and validated, in file-name order.
func Docs() ([]corpus.Named, error) { return corpus.ParseFS(files, "content") }
