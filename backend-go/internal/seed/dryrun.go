package seed

import (
	"context"
	"sort"

	"github.com/gaamtachi/advisor/internal/corpus"
)

// Report is what a dry run found.
type Report struct {
	Documents    int
	Loaded       int
	Chunks       int
	LoadedAgain  int // documents a second run would load; 0 means the checksum skip works
	ByLanguage   map[string]int
	LongestChunk int
	Titles       []string
}

type memCatalog struct{ sums map[string]string }

func (c *memCatalog) Checksum(_ context.Context, id string) (string, bool, error) {
	s, ok := c.sums[id]
	return s, ok, nil
}
func (c *memCatalog) Save(_ context.Context, d corpus.Doc, _ []corpus.Piece) error {
	c.sums[d.ID] = d.Checksum
	return nil
}

type memEmbed struct{}

func (memEmbed) EmbedPassages(_ context.Context, t []string) ([][]float32, error) {
	out := make([][]float32, len(t))
	for i := range out {
		out[i] = []float32{1}
	}
	return out, nil
}

type memIndex struct{ chunks int }

func (m *memIndex) Upsert(_ context.Context, c []corpus.Chunk) error { m.chunks += len(c); return nil }
func (m *memIndex) DeleteDocument(context.Context, string) error     { return nil }

// DryRun pushes the built-in notes through the real loader (parsing, chunking, checksum skip)
// into memory instead of Postgres and the search index. It needs no network, database or keys,
// so it shows whether `advisor seed` would accept the notes. It proves nothing about real
// embeddings or the real index.
func DryRun(ctx context.Context) (Report, error) {
	docs, err := Docs()
	if err != nil {
		return Report{}, err
	}
	rep := Report{Documents: len(docs), ByLanguage: map[string]int{}}
	idx := &memIndex{}
	l := &corpus.Loader{Catalog: &memCatalog{sums: map[string]string{}}, Embed: memEmbed{}, Index: idx}
	if rep.Loaded, err = l.RunDocs(ctx, docs); err != nil {
		return rep, err
	}
	if rep.LoadedAgain, err = l.RunDocs(ctx, docs); err != nil {
		return rep, err
	}
	rep.Chunks = idx.chunks
	for _, d := range docs {
		rep.ByLanguage[d.Doc.Language]++
		rep.Titles = append(rep.Titles, d.Name)
		for _, p := range corpus.Chunks(d.Doc) {
			if n := len([]rune(p.Text)); n > rep.LongestChunk {
				rep.LongestChunk = n
			}
		}
	}
	sort.Strings(rep.Titles)
	return rep, nil
}
