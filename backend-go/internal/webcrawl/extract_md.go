package webcrawl

import (
	"strings"

	htmltomarkdown "github.com/JohannesKaufmann/html-to-markdown/v2"
)

// ExtractMarkdown converts a raw HTML page into a title and clean markdown body.
// It strips nav/header/footer/aside/form/script/style/svg/iframe first, isolates
// the <article> or <main> element when present, then uses html-to-markdown for
// structure-preserving conversion: headings, lists, bold and inline code are
// preserved as proper markdown instead of collapsing everything to flat text.
func ExtractMarkdown(page string) (title, md string) {
	// reuse compiled regexes already defined in crawl.go
	if m := reTitle.FindStringSubmatch(page); m != nil {
		raw := reTag.ReplaceAllString(m[1], "")
		title = strings.TrimSpace(htmlUnescape(raw))
		// strip trailing site name: "Title | Site" or "Title - Site Name"
		if i := strings.LastIndex(title, " | "); i > 0 {
			title = strings.TrimSpace(title[:i])
		} else if i := strings.LastIndex(title, " - "); i > 0 {
			suffix := title[i+3:]
			// only trim when the suffix is short (site name, not a subtitle)
			if len([]rune(suffix)) < 50 && !strings.ContainsAny(suffix, ".,;") {
				title = strings.TrimSpace(title[:i])
			}
		}
	}

	// Drop noisy chrome before converting.
	cleaned := reDrop.ReplaceAllString(page, "")

	// Prefer <article> or <main> when present to avoid sidebar/footer noise.
	if m := reMain.FindStringSubmatch(cleaned); m != nil {
		cleaned = "<" + m[1] + ">" + m[2] + "</" + m[1] + ">"
	}

	result, err := htmltomarkdown.ConvertString(cleaned)
	if err != nil {
		// fall back to plain-text extraction on conversion failure
		_, text := Extract(page)
		return title, text
	}

	// Post-process: collapse 3+ blank lines, trim trailing whitespace per line,
	// and strip leading nav noise (image links, hotlines) before the first real heading.
	lines := strings.Split(result, "\n")
	var out []string
	blanks := 0
	firstHeading := -1
	for i, l := range lines {
		if firstHeading < 0 && (strings.HasPrefix(strings.TrimSpace(l), "# ") || strings.HasPrefix(strings.TrimSpace(l), "## ")) {
			firstHeading = i
		}
		_ = firstHeading
		l = strings.TrimRight(l, " \t")
		if strings.TrimSpace(l) == "" {
			blanks++
			if blanks <= 2 {
				out = append(out, "")
			}
		} else {
			blanks = 0
			out = append(out, l)
		}
	}

	// Drop everything before the first h1/h2 heading if it's pure boilerplate
	// (only image links and short nav lines, no real sentence content).
	if firstHeading > 0 {
		pre := lines[:firstHeading]
		hasContent := false
		for _, l := range pre {
			t := strings.TrimSpace(l)
			// A line is "real content" if it has 60+ chars that aren't just an image link
			if len([]rune(t)) > 60 && !strings.HasPrefix(t, "[![") && !strings.HasPrefix(t, "![]") {
				hasContent = true
				break
			}
		}
		if !hasContent {
			// rebuild out from the heading onward
			out = nil
			blanks = 0
			for _, l := range lines[firstHeading:] {
				l = strings.TrimRight(l, " \t")
				if strings.TrimSpace(l) == "" {
					blanks++
					if blanks <= 2 {
						out = append(out, "")
					}
				} else {
					blanks = 0
					out = append(out, l)
				}
			}
		}
	}

	md = strings.TrimSpace(strings.Join(out, "\n"))
	return title, md
}
