package main

import "testing"

func TestSeedWanted(t *testing.T) {
	cases := []struct {
		env, set string
		want     bool
	}{
		{"development", "", true},
		{"production", "", false},
		{"production", "true", true},
		{"production", " TRUE ", true},
		{"development", "false", false},
		{"development", "0", false},
		{"production", "false", false},
	}
	for _, c := range cases {
		if got := seedWanted(c.env, c.set); got != c.want {
			t.Errorf("seedWanted(%q,%q)=%v", c.env, c.set, got)
		}
	}
}
