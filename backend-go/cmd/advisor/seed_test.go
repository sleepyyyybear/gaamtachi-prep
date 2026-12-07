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

func TestParseForceReembedArgs(t *testing.T) {
	cases := []struct {
		name             string
		args             []string
		positionalCount  int
		wantPaths        []string
		wantForceReembed bool
		wantErr          bool
	}{
		{name: "ingest flag before path", args: []string{"--force-reembed", "./corpus"}, positionalCount: 1, wantPaths: []string{"./corpus"}, wantForceReembed: true},
		{name: "ingest flag after path", args: []string{"./corpus", "--force-reembed"}, positionalCount: 1, wantPaths: []string{"./corpus"}, wantForceReembed: true},
		{name: "seed flag", args: []string{"--force-reembed"}, positionalCount: 0, wantForceReembed: true},
		{name: "default", args: []string{"./corpus"}, positionalCount: 1, wantPaths: []string{"./corpus"}},
		{name: "unknown flag", args: []string{"--force"}, positionalCount: 0, wantErr: true},
		{name: "wrong positional count", args: nil, positionalCount: 1, wantErr: true},
	}
	for _, test := range cases {
		t.Run(test.name, func(t *testing.T) {
			paths, force, err := parseForceReembedArgs(test.args, test.positionalCount, "usage")
			if (err != nil) != test.wantErr {
				t.Fatalf("error = %v, wantErr=%v", err, test.wantErr)
			}
			if err != nil {
				return
			}
			if force != test.wantForceReembed || len(paths) != len(test.wantPaths) {
				t.Fatalf("parsed paths=%v force=%v", paths, force)
			}
			for i := range paths {
				if paths[i] != test.wantPaths[i] {
					t.Fatalf("parsed paths=%v, want %v", paths, test.wantPaths)
				}
			}
		})
	}
}
