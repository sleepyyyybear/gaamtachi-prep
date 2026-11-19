package webcrawl

import (
	"html"
)

// htmlUnescape is a thin wrapper so extract_md.go can call it without importing "html" directly.
func htmlUnescape(s string) string { return html.UnescapeString(s) }
