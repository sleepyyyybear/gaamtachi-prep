// Package dbinit creates the MySQL database and the application account. It uses only the
// standard library so the statements and the name checks can be unit-tested without a server.
//
// MySQL does not accept placeholders for identifiers, so every name that goes into a statement
// is validated against a strict pattern first. Passwords go through placeholders; the admin
// connection must therefore be opened with interpolateParams=true (store.InitDatabase does).
package dbinit

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"regexp"
)

// Options describes what to create.
type Options struct {
	Database  string // required
	User      string // application account; empty skips account creation
	Password  string // required when User is set
	UserHost  string // default "%"
	Charset   string // default utf8mb4
	Collation string // default utf8mb4_unicode_ci
}

// Execer is the part of *sql.DB or *sql.Conn that Run needs.
type Execer interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
}

var (
	identRe = regexp.MustCompile(`^[A-Za-z0-9_]{1,64}$`)
	userRe  = regexp.MustCompile(`^[A-Za-z0-9_]{1,32}$`)
	hostRe  = regexp.MustCompile(`^[A-Za-z0-9_.%:-]{1,255}$`)
	setRe   = regexp.MustCompile(`^[a-z0-9_]{1,64}$`)
)

// Grants are the privileges the application account gets on its own database only. The set is
// what goose migrations and the service need, and nothing that reaches other databases.
const Grants = "SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES"

// Statement is one SQL statement and its arguments.
type Statement struct {
	SQL  string
	Args []any
}

func (o *Options) defaults() {
	if o.UserHost == "" {
		o.UserHost = "%"
	}
	if o.Charset == "" {
		o.Charset = "utf8mb4"
	}
	if o.Collation == "" {
		o.Collation = "utf8mb4_unicode_ci"
	}
}

// Validate checks every value that is placed into a statement as an identifier.
func (o Options) Validate() error {
	o.defaults()
	switch {
	case !identRe.MatchString(o.Database):
		return fmt.Errorf("database name %q: use letters, digits and underscore, up to 64 characters", o.Database)
	case !setRe.MatchString(o.Charset), !setRe.MatchString(o.Collation):
		return errors.New("charset and collation must be lower-case letters, digits and underscore")
	}
	if o.User != "" {
		if !userRe.MatchString(o.User) {
			return fmt.Errorf("user name %q: use letters, digits and underscore, up to 32 characters", o.User)
		}
		if !hostRe.MatchString(o.UserHost) {
			return fmt.Errorf("user host %q is not a valid host pattern", o.UserHost)
		}
		if o.Password == "" {
			return errors.New("the application account needs a password")
		}
	}
	return nil
}

// Plan returns the statements in the order they must run. Every one is safe to repeat.
func Plan(o Options) ([]Statement, error) {
	if err := o.Validate(); err != nil {
		return nil, err
	}
	o.defaults()
	out := []Statement{{
		SQL: fmt.Sprintf("CREATE DATABASE IF NOT EXISTS `%s` CHARACTER SET %s COLLATE %s",
			o.Database, o.Charset, o.Collation),
	}}
	if o.User != "" {
		acct := fmt.Sprintf("'%s'@'%s'", o.User, o.UserHost)
		out = append(out,
			Statement{SQL: "CREATE USER IF NOT EXISTS " + acct + " IDENTIFIED BY ?", Args: []any{o.Password}},
			// Keeps the password in step with DATABASE_URL when the account already exists.
			Statement{SQL: "ALTER USER " + acct + " IDENTIFIED BY ?", Args: []any{o.Password}},
			Statement{SQL: fmt.Sprintf("GRANT %s ON `%s`.* TO %s", Grants, o.Database, acct)},
		)
	}
	return out, nil
}

// Run executes the plan. Logf receives one line per step and never a password.
func Run(ctx context.Context, ex Execer, o Options, logf func(string, ...any)) error {
	plan, err := Plan(o)
	if err != nil {
		return err
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	for _, st := range plan {
		if _, err := ex.ExecContext(ctx, st.SQL, st.Args...); err != nil {
			// The server's message can quote the statement; the statement holds no password
			// (it is an argument), so it is safe to return as is.
			return fmt.Errorf("%s: %w", firstWords(st.SQL, 3), err)
		}
		logf("done: %s", firstWords(st.SQL, 3))
	}
	return nil
}

func firstWords(s string, n int) string {
	words := 0
	for i, r := range s {
		if r == ' ' {
			words++
			if words == n {
				return s[:i]
			}
		}
	}
	return s
}
