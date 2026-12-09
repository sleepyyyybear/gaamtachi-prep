package advisor

import (
	"math"
	"sort"
	"strings"
)

const reciprocalRankConstant = 60

type fusedPassage struct {
	passage Passage
	score   float64
}

func fuseRankedPassages(lists [][]Passage, weights []float64, k int) []Passage {
	if k < 1 {
		k = reciprocalRankConstant
	}
	byID := make(map[string]*fusedPassage)
	byText := make(map[string]*fusedPassage)
	for listIndex, passages := range lists {
		weight := 1.0
		if listIndex < len(weights) && weights[listIndex] > 0 && !math.IsNaN(weights[listIndex]) && !math.IsInf(weights[listIndex], 0) {
			weight = weights[listIndex]
		}
		seen := make(map[string]bool, len(passages)*2)
		for rank, passage := range passages {
			idKey := ""
			if passage.ID != "" {
				idKey = "id:" + passage.ID
			}
			textKey := ""
			if normalized := normalizePassageText(passage.Text); normalized != "" {
				textKey = "text:" + normalized
			}
			if (idKey != "" && seen[idKey]) || (textKey != "" && seen[textKey]) {
				continue
			}
			if idKey != "" {
				seen[idKey] = true
			}
			if textKey != "" {
				seen[textKey] = true
			}

			candidate := byID[idKey]
			if candidate == nil && textKey != "" {
				candidate = byText[textKey]
			}
			if candidate == nil {
				candidate = &fusedPassage{passage: passage}
			} else if candidate.passage.ID == "" && passage.ID != "" {
				candidate.passage = passage
			}
			candidate.score += weight / float64(k+rank+1)
			if idKey != "" {
				byID[idKey] = candidate
			}
			if textKey != "" {
				byText[textKey] = candidate
			}
		}
	}

	unique := make(map[*fusedPassage]bool, len(byID)+len(byText))
	results := make([]*fusedPassage, 0, len(byID)+len(byText))
	for _, candidate := range byID {
		if !unique[candidate] {
			unique[candidate] = true
			results = append(results, candidate)
		}
	}
	for _, candidate := range byText {
		if !unique[candidate] {
			unique[candidate] = true
			results = append(results, candidate)
		}
	}
	sort.Slice(results, func(i, j int) bool {
		if results[i].score != results[j].score {
			return results[i].score > results[j].score
		}
		return passageLess(results[i].passage, results[j].passage)
	})
	out := make([]Passage, len(results))
	for i, candidate := range results {
		out[i] = candidate.passage
	}
	return out
}

func normalizePassageText(text string) string {
	return strings.ToLower(strings.Join(strings.Fields(text), " "))
}

func passageLess(a, b Passage) bool {
	if a.ID != b.ID {
		return a.ID < b.ID
	}
	if a.Language != b.Language {
		return a.Language < b.Language
	}
	if a.DocType != b.DocType {
		return a.DocType < b.DocType
	}
	if a.Title != b.Title {
		return a.Title < b.Title
	}
	if a.Version != b.Version {
		return a.Version < b.Version
	}
	return a.Text < b.Text
}
