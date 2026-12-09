package advisor

import "strings"

func finalPassageCount(configured int) int {
	if configured < 1 || configured > maxFinalPassages {
		return maxFinalPassages
	}
	return configured
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func limitCandidatesPerDocument(passages []Passage, limit, perDocument int) []Passage {
	if limit < 1 || perDocument < 1 {
		return nil
	}
	selected := make([]Passage, 0, minInt(len(passages), limit))
	docCounts := make(map[string]int)
	seenIDs := make(map[string]bool)
	seenText := make(map[string]bool)
	for _, passage := range passages {
		if passage.ID != "" && seenIDs[passage.ID] {
			continue
		}
		textKey := normalizePassageText(passage.Text)
		if textKey != "" && seenText[textKey] {
			continue
		}
		docID := documentKey(passage)
		if docCounts[docID] >= perDocument {
			continue
		}
		if passage.ID != "" {
			seenIDs[passage.ID] = true
		}
		if textKey != "" {
			seenText[textKey] = true
		}
		docCounts[docID]++
		selected = append(selected, passage)
		if len(selected) == limit {
			break
		}
	}
	return selected
}

func selectFinalPassages(passages []Passage, limit, perDocument, reserveGuidelines int) []Passage {
	if limit > maxFinalPassages {
		limit = maxFinalPassages
	}
	if limit < 1 || perDocument < 1 {
		return nil
	}
	if reserveGuidelines > limit {
		reserveGuidelines = limit
	}
	selected := make(map[int]bool, limit)
	seenIDs := make(map[string]bool, limit)
	seenText := make(map[string]bool, limit)
	docCounts := make(map[string]int)
	add := func(index int) bool {
		passage := passages[index]
		if passage.ID != "" && seenIDs[passage.ID] {
			return false
		}
		textKey := normalizePassageText(passage.Text)
		if textKey != "" && seenText[textKey] {
			return false
		}
		docID := documentKey(passage)
		if docCounts[docID] >= perDocument {
			return false
		}
		selected[index] = true
		if passage.ID != "" {
			seenIDs[passage.ID] = true
		}
		if textKey != "" {
			seenText[textKey] = true
		}
		docCounts[docID]++
		return true
	}

	reserved := 0
	for i, passage := range passages {
		if reserved >= reserveGuidelines || passage.DocType != "guideline" {
			continue
		}
		if add(i) {
			reserved++
		}
	}
	for i := range passages {
		if len(selected) >= limit {
			break
		}
		add(i)
	}
	out := make([]Passage, 0, len(selected))
	for i, passage := range passages {
		if selected[i] {
			out = append(out, passage)
		}
	}
	return out
}

func documentKey(passage Passage) string {
	if documentID := strings.TrimSpace(passage.DocumentID); documentID != "" {
		return documentID
	}
	if passage.ID != "" {
		return "passage:" + passage.ID
	}
	return "text:" + normalizePassageText(passage.Text)
}
