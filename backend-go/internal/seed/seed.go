// Package seed holds historical starter notes used by the offline seed-check utility. Live corpus
// content is maintained and synchronized by the Python data-pipeline backend-sync job.
//
// The files in content/ remain available for Go parser compatibility checks; the advisor service
// does not embed or load them. SOURCES.md says where each file came from.
//
// These are team notes written from public pages, NOT reviewed clinical text. Every file's
// `source` header says so. They are not written to the live Advisor corpus.
package seed

import (
	"embed"

	"github.com/gaamtachi/advisor/internal/corpus"
)

//go:embed content/*.md
var files embed.FS

// Docs returns the compiled-in documents, parsed and validated, in file-name order.
func Docs() ([]corpus.Named, error) { return corpus.ParseFS(files, "content") }
