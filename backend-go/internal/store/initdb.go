package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/go-sql-driver/mysql"

	"github.com/gaamtachi/advisor/internal/dbinit"
)

// InitConfig drives InitDatabase.
type InitConfig struct {
	// AdminDSN is an account that may CREATE DATABASE and CREATE USER, normally root. The
	// database name in it is ignored.
	AdminDSN string
	// AppDSN is DATABASE_URL: it names the database, the application account and its password.
	AppDSN string
	// UserHost is the host part of the application account ("%" by default; use "localhost"
	// or a subnet such as "10.0.%" in production).
	UserHost string
	Logf     func(string, ...any)
}

// InitDatabase creates the database from AppDSN and, when the application account differs from
// the admin account, creates that account with rights on that database only. It is safe to
// run again. It does not create tables; `advisor migrate` (or Init followed by Migrate in the
// initdb command) does that with the application account.
func InitDatabase(ctx context.Context, c InitConfig) error {
	app, err := ParseDSN(c.AppDSN)
	if err != nil {
		return err
	}
	if app.DBName == "" {
		return errors.New("DATABASE_URL must name the database, for example .../advisor?parseTime=true")
	}
	admin, err := ParseDSN(c.AdminDSN)
	if err != nil {
		return errors.New("DATABASE_ADMIN_URL is not a valid MySQL DSN")
	}
	admin.DBName = ""              // the database may not exist yet
	admin.InterpolateParams = true // the password travels as an argument of CREATE USER
	admin.Timeout = 10 * time.Second

	opts := dbinit.Options{Database: app.DBName, UserHost: c.UserHost}
	if app.User != "" && app.User != admin.User {
		opts.User, opts.Password = app.User, app.Passwd
	}

	conn, err := mysql.NewConnector(admin)
	if err != nil {
		return err
	}
	db := sql.OpenDB(conn)
	defer db.Close()
	db.SetMaxOpenConns(1)
	if err := db.PingContext(ctx); err != nil {
		return fmt.Errorf("cannot reach MySQL at %s with the admin account: %w", admin.Addr, err)
	}
	return dbinit.Run(ctx, db, opts, c.Logf)
}
