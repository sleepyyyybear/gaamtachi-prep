// Package sparse turns Vietnamese or English text into a Qdrant sparse vector.
//
// Qdrant stores sparse vectors as (index, value) pairs and does not tokenize for us, so the
// tokenizer lives here. Text is lower-cased and stripped of accents ("điều trị" and "dieu tri"
// match, which matters because people type Vietnamese with and without marks), split into
// words, and each word and each pair of neighbouring words is hashed to a 32-bit index.
// Vietnamese words are mostly several syllables, so pairs carry real meaning.
//
// The collection is created with the IDF modifier, so Qdrant supplies the inverse document
// frequency; document values here are only a saturated term frequency.
package sparse

import (
	"hash/fnv"
	"sort"
	"strings"
	"unicode"
)

// Vector is a sparse vector with strictly increasing, unique indices.
type Vector struct {
	Indices []uint32
	Values  []float32
}

// Empty reports whether the vector has no entries.
func (v Vector) Empty() bool { return len(v.Indices) == 0 }

const k1 = 1.2

var folds = buildFolds()

func buildFolds() map[rune]rune {
	groups := map[rune]string{
		'a': "àáạảãâầấậẩẫăằắặẳẵ",
		'e': "èéẹẻẽêềếệểễ",
		'i': "ìíịỉĩ",
		'o': "òóọỏõôồốộổỗơờớợởỡ",
		'u': "ùúụủũưừứựửữ",
		'y': "ỳýỵỷỹ",
		'd': "đ",
	}
	m := make(map[rune]rune)
	for base, chars := range groups {
		for _, r := range chars {
			m[r] = base
		}
	}
	return m
}

// Fold lower-cases s and removes Vietnamese accents. Combining marks (text typed in NFD form)
// are dropped too, so NFC and NFD spellings of the same word fold to the same string.
func Fold(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for _, r := range strings.ToLower(s) {
		if r >= 0x0300 && r <= 0x036F {
			continue
		}
		if f, ok := folds[r]; ok {
			r = f
		}
		b.WriteRune(r)
	}
	return b.String()
}

// Tokens returns the folded words of s. Single letters are dropped (they are mostly noise);
// single digits are kept because doses and counts matter.
func Tokens(s string) []string {
	words := strings.FieldsFunc(Fold(s), func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	out := words[:0]
	for _, w := range words {
		if len([]rune(w)) == 1 && !unicode.IsDigit([]rune(w)[0]) {
			continue
		}
		out = append(out, w)
	}
	return out
}

func hash(s string) uint32 {
	h := fnv.New32a()
	_, _ = h.Write([]byte(s))
	return h.Sum32()
}

// features returns every word and every neighbouring pair, each with its count.
func features(s string) map[uint32]float32 {
	toks := Tokens(s)
	counts := make(map[uint32]float32, len(toks)*2)
	for i, t := range toks {
		counts[hash(t)]++
		if i+1 < len(toks) {
			counts[hash(t+"_"+toks[i+1])]++
		}
	}
	return counts
}

func sorted(m map[uint32]float32, value func(float32) float32) Vector {
	idx := make([]uint32, 0, len(m))
	for k := range m {
		idx = append(idx, k)
	}
	sort.Slice(idx, func(i, j int) bool { return idx[i] < idx[j] })
	vals := make([]float32, len(idx))
	for i, k := range idx {
		vals[i] = value(m[k])
	}
	return Vector{Indices: idx, Values: vals}
}

// Document encodes a stored passage: value = tf·(k1+1)/(tf+k1).
func Document(text string) Vector {
	return sorted(features(text), func(tf float32) float32 { return tf * (k1 + 1) / (tf + k1) })
}

// Query encodes a search query: every distinct feature counts once.
func Query(text string) Vector {
	return sorted(features(text), func(float32) float32 { return 1 })
}
