package dbinit

import (
	"context"
	"database/sql"
	"strings"
	"testing"
)

type rec struct {
	sqls []string
	args [][]any
}

func (r *rec) ExecContext(_ context.Context, q string, a ...any) (sql.Result, error) {
	r.sqls = append(r.sqls, q)
	r.args = append(r.args, a)
	return nil, nil
}

func TestPlanDatabaseOnly(t *testing.T) {
	p, err := Plan(Options{Database: "advisor"})
	if err != nil || len(p) != 1 {
		t.Fatalf("plan %v err %v", p, err)
	}
	want := "CREATE DATABASE IF NOT EXISTS `advisor` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
	if p[0].SQL != want {
		t.Fatalf("got %q", p[0].SQL)
	}
}

func TestPlanWithUserKeepsPasswordOutOfSQL(t *testing.T) {
	r := &rec{}
	err := Run(context.Background(), r, Options{Database: "advisor", User: "advisor", Password: "p'w\"; DROP", UserHost: "10.0.%"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(r.sqls) != 4 {
		t.Fatalf("want 4 statements, got %d", len(r.sqls))
	}
	for _, q := range r.sqls {
		if strings.Contains(q, "DROP") && !strings.HasPrefix(q, "GRANT") {
			t.Fatalf("password leaked into SQL: %q", q)
		}
	}
	if r.args[1][0] != "p'w\"; DROP" || r.args[2][0] != "p'w\"; DROP" {
		t.Fatal("password must travel as an argument")
	}
	if !strings.Contains(r.sqls[3], "ON `advisor`.* TO 'advisor'@'10.0.%'") {
		t.Fatalf("grant: %q", r.sqls[3])
	}
	if strings.Contains(r.sqls[3], "ALL PRIVILEGES") || strings.Contains(r.sqls[3], "*.*") {
		t.Fatal("grant too wide")
	}
}

func TestValidateRejectsInjection(t *testing.T) {
	bad := []Options{
		{Database: "a`; DROP DATABASE x; --"},
		{Database: ""},
		{Database: "ok", User: "u'; --", Password: "x"},
		{Database: "ok", User: "u", Password: "x", UserHost: "%' OR '1'='1"},
		{Database: "ok", User: "u"},
		{Database: "ok", Charset: "utf8mb4; DROP"},
	}
	for i, o := range bad {
		if _, err := Plan(o); err == nil {
			t.Errorf("case %d accepted: %+v", i, o)
		}
	}
}
