// seedcheck runs the built-in seed notes through the loader in memory and prints a report. It
// needs no database, keys or network. Run it with: go run ./cmd/seedcheck
package main

import (
	"context"
	"fmt"
	"os"

	"github.com/gaamtachi/advisor/internal/seed"
)

func main() {
	rep, err := seed.DryRun(context.Background())
	if err != nil {
		fmt.Fprintln(os.Stderr, "seed dry run failed:", err)
		os.Exit(1)
	}
	fmt.Printf("notes: %d  loaded on first run: %d  loaded on second run: %d (0 = skip works)\n", rep.Documents, rep.Loaded, rep.LoadedAgain)
	fmt.Printf("passages: %d  longest passage: %d characters  by language: %v\n", rep.Chunks, rep.LongestChunk, rep.ByLanguage)
	for _, n := range rep.Titles {
		fmt.Println(" -", n)
	}
	if rep.Loaded != rep.Documents || rep.LoadedAgain != 0 {
		os.Exit(1)
	}
}
