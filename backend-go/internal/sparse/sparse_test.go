package sparse

import (
	"reflect"
	"sort"
	"testing"
)

func TestFoldRemovesVietnameseMarks(t *testing.T) {
	cases := map[string]string{
		"Điều trị dự phòng":  "dieu tri du phong",
		"PrEP uống mỗi ngày": "prep uong moi ngay",
		"TÁC DỤNG PHỤ":       "tac dung phu",
	}
	for in, want := range cases {
		if got := Fold(in); got != want {
			t.Errorf("Fold(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestFoldNFCAndNFDMatch(t *testing.T) {
	nfc := "ế"   // U+1EBF
	nfd := "ế" // e + circumflex + acute
	if Fold(nfc) != "e" || Fold(nfd) != "e" {
		t.Fatalf("NFC %q NFD %q", Fold(nfc), Fold(nfd))
	}
}

func TestTokensDropSingleLettersKeepDigits(t *testing.T) {
	got := Tokens("Uống 1 viên, a b mỗi ngày")
	want := []string{"uong", "1", "vien", "moi", "ngay"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v want %v", got, want)
	}
}

func TestAccentedAndPlainQueriesMatch(t *testing.T) {
	a, b := Query("tác dụng phụ"), Query("tac dung phu")
	if !reflect.DeepEqual(a, b) {
		t.Fatal("accented and plain queries should encode the same")
	}
}

func TestIndicesSortedUniqueAndLengthsMatch(t *testing.T) {
	v := Document("uống PrEP mỗi ngày, uống đều mỗi ngày")
	if len(v.Indices) != len(v.Values) || v.Empty() {
		t.Fatalf("bad vector %+v", v)
	}
	if !sort.SliceIsSorted(v.Indices, func(i, j int) bool { return v.Indices[i] < v.Indices[j] }) {
		t.Fatal("indices not sorted")
	}
	for i := 1; i < len(v.Indices); i++ {
		if v.Indices[i] == v.Indices[i-1] {
			t.Fatal("duplicate index")
		}
	}
}

func TestRepeatedTermScoresHigherButSaturates(t *testing.T) {
	one := Document("ngay")
	many := Document("ngay ngay ngay ngay ngay ngay")
	if many.Values[0] <= one.Values[0] {
		t.Fatal("more occurrences should weigh more")
	}
	if many.Values[0] >= k1+1 {
		t.Fatal("weight must saturate below k1+1")
	}
}

func TestEmptyText(t *testing.T) {
	if !Query("  ,. ").Empty() || !Document("").Empty() {
		t.Fatal("expected empty vectors")
	}
}
