package seed

import (
	"context"
	"strings"
	"testing"

	"github.com/gaamtachi/advisor/internal/corpus"
)

func TestSeedFilesParseAndAreLabelledAsDraft(t *testing.T) {
	docs, err := Docs()
	if err != nil {
		t.Fatal(err)
	}
	if len(docs) < 36 {
		t.Fatalf("only %d seed documents", len(docs))
	}
	ids := map[string]bool{}
	for _, nd := range docs {
		d := nd.Doc
		if ids[d.ID] {
			t.Errorf("%s: duplicate document id", nd.Name)
		}
		ids[d.ID] = true
		if !strings.HasPrefix(d.Version, "seed-") {
			t.Errorf("%s: version %q should start with seed-", nd.Name, d.Version)
		}
		if !(strings.Contains(d.Source, "DRAFT") || strings.Contains(d.Source, "BẢN NHÁP")) || !strings.Contains(d.Source, "http") {
			t.Errorf("%s: source must say DRAFT and give a link: %q", nd.Name, d.Source)
		}
		if len([]rune(d.Title)) > 255 || len(d.Version) > 64 {
			t.Errorf("%s: header too long for the table", nd.Name)
		}
		for _, p := range corpus.Chunks(d) {
			if len([]rune(p.Text)) > corpus.MaxChunkRunes {
				t.Errorf("%s: passage too long", nd.Name)
			}
		}
	}
}

// The seed must never state things as national rules beyond the notes' sources, and must send
// readers to a clinic for what it leaves out.
func TestSeedDoesNotPromiseFreePrEP(t *testing.T) {
	docs, _ := Docs()
	for _, nd := range docs {
		low := strings.ToLower(nd.Doc.Body)
		for _, bad := range []string{"miễn phí cho mọi", "đều được miễn phí", "always free", "is free for everyone"} {
			if strings.Contains(low, bad) {
				t.Errorf("%s says %q", nd.Name, bad)
			}
		}
	}
}

type fakeCatalog struct{ sums map[string]string }

func (c *fakeCatalog) Checksum(_ context.Context, id string) (string, bool, error) {
	s, ok := c.sums[id]
	return s, ok, nil
}
func (c *fakeCatalog) Save(_ context.Context, d corpus.Doc, _ []corpus.Piece) error {
	c.sums[d.ID] = d.Checksum
	return nil
}

type fakeEmbed struct{}

func (fakeEmbed) EmbedPassages(_ context.Context, t []string) ([][]float32, error) {
	out := make([][]float32, len(t))
	for i := range out {
		out[i] = []float32{1}
	}
	return out, nil
}

type fakeIndex struct{ n int }

func (f *fakeIndex) Upsert(_ context.Context, c []corpus.Chunk) error { f.n += len(c); return nil }
func (f *fakeIndex) DeleteDocument(context.Context, string) error     { return nil }

func TestSeedLoadsOnceAndIsIdempotent(t *testing.T) {
	docs, err := Docs()
	if err != nil {
		t.Fatal(err)
	}
	l := &corpus.Loader{Catalog: &fakeCatalog{sums: map[string]string{}}, Embed: fakeEmbed{}, Index: &fakeIndex{}}
	n, err := l.RunDocs(context.Background(), docs)
	if err != nil || n != len(docs) {
		t.Fatalf("first run: %d, %v", n, err)
	}
	n, err = l.RunDocs(context.Background(), docs)
	if err != nil || n != 0 {
		t.Fatalf("second run should load nothing: %d, %v", n, err)
	}
}

func TestDryRunReport(t *testing.T) {
	rep, err := DryRun(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if rep.Loaded != rep.Documents || rep.LoadedAgain != 0 || rep.Chunks < rep.Documents {
		t.Fatalf("unexpected report: %+v", rep)
	}
}
