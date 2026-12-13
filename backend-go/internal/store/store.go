// Package store is the MySQL side: identity, sessions, consent, usage and the guideline corpus.
// It stores nothing about questions or answers.
//
// DATABASE_URL is a go-sql-driver DSN, for example
//
//	advisor:secret@tcp(127.0.0.1:3306)/advisor?parseTime=true&loc=UTC
//
// Open always forces the options the code relies on: parseTime, UTC, utf8mb4, session time zone
// +00:00 and clientFoundRows=false (TakeUsage reads "0 rows affected" as "cap reached").
package store

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/gaamtachi/advisor/internal/backupstore"
	"github.com/go-sql-driver/mysql"
)

const dateLayout = "2006-01-02"

type Store struct {
	db         *sql.DB
	sessionTTL time.Duration
	monthCap   int
	now        func() time.Time
}

// ParseDSN reads a DSN and applies the options this package depends on.
func ParseDSN(dsn string) (*mysql.Config, error) {
	cfg, err := mysql.ParseDSN(dsn)
	if err != nil {
		return nil, errors.New("DATABASE_URL is not a valid MySQL DSN") // never echo the DSN: it holds the password
	}
	cfg.ParseTime = true
	cfg.Loc = time.UTC
	cfg.ClientFoundRows = false
	cfg.Collation = "utf8mb4_unicode_ci"
	if cfg.Timeout == 0 {
		cfg.Timeout = 5 * time.Second
	}
	if cfg.Params == nil {
		cfg.Params = map[string]string{}
	}
	cfg.Params["time_zone"] = "'+00:00'"
	return cfg, nil
}

func Open(ctx context.Context, dsn string, sessionTTL time.Duration, monthlyCap int) (*Store, error) {
	cfg, err := ParseDSN(dsn)
	if err != nil {
		return nil, err
	}
	conn, err := mysql.NewConnector(cfg)
	if err != nil {
		return nil, err
	}
	db := sql.OpenDB(conn)
	db.SetMaxOpenConns(20)
	db.SetMaxIdleConns(5)
	db.SetConnMaxLifetime(5 * time.Minute)
	if err := db.PingContext(ctx); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot reach MySQL at %s: %w", cfg.Addr, err)
	}
	return &Store{db: db, sessionTTL: sessionTTL, monthCap: monthlyCap, now: time.Now}, nil
}

func (s *Store) Close() error                   { return s.db.Close() }
func (s *Store) Ping(ctx context.Context) error { return s.db.PingContext(ctx) }
func (s *Store) DB() *sql.DB                    { return s.db }

func (s *Store) utc() time.Time { return s.now().UTC() }

func (s *Store) CreateSession(ctx context.Context, tokenHash, subject []byte, provider string) error {
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO sessions (token_hash, subject_hash, provider, expires_at) VALUES (?,?,?,?)`,
		tokenHash, subject, provider, s.utc().Add(s.sessionTTL))
	return err
}

// LookupSession returns the subject of a live session and slides its expiry, writing at most
// once a minute per session.
func (s *Store) LookupSession(ctx context.Context, tokenHash []byte) ([]byte, bool, error) {
	var subject []byte
	var expires time.Time
	err := s.db.QueryRowContext(ctx,
		`SELECT subject_hash, expires_at FROM sessions
		  WHERE token_hash = ? AND revoked_at IS NULL AND expires_at > ?`,
		tokenHash, s.utc()).Scan(&subject, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	next := s.utc().Add(s.sessionTTL)
	if next.Sub(expires) > time.Minute {
		if _, err := s.db.ExecContext(ctx, `UPDATE sessions SET expires_at = ? WHERE token_hash = ?`, next, tokenHash); err != nil {
			return nil, false, err
		}
	}
	return subject, true, nil
}

func (s *Store) RevokeSession(ctx context.Context, tokenHash []byte) error {
	_, err := s.db.ExecContext(ctx,
		`UPDATE sessions SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL`, s.utc(), tokenHash)
	return err
}

// SetConsent records or withdraws consent. Withdrawing keeps the account row (and its usage
// count, so withdrawing and granting again does not reset the month).
func (s *Store) SetConsent(ctx context.Context, subject []byte, granted bool) error {
	var at any // nil stores NULL
	if granted {
		at = s.utc()
	}
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO advisor_accounts (subject_hash, consent_at) VALUES (?, ?)
		 ON DUPLICATE KEY UPDATE consent_at = VALUES(consent_at)`,
		subject, at)
	return err
}

func (s *Store) HasConsent(ctx context.Context, subject []byte) (bool, error) {
	var ok bool
	err := s.db.QueryRowContext(ctx,
		`SELECT EXISTS (SELECT 1 FROM advisor_accounts WHERE subject_hash = ? AND consent_at IS NOT NULL)`,
		subject).Scan(&ok)
	return ok, err
}

// EraseSubject deletes the account (usage cascades) and every session of the subject.
func (s *Store) EraseSubject(ctx context.Context, subject []byte) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback() //nolint:errcheck
	if _, err := tx.ExecContext(ctx, `DELETE FROM advisor_backup_events WHERE subject_hash = ?`, subject); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM advisor_backup_state WHERE subject_hash = ?`, subject); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM advisor_accounts WHERE subject_hash = ?`, subject); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM sessions WHERE subject_hash = ?`, subject); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) PushBackupEvents(ctx context.Context, subject []byte, events []backupstore.Event) (backupstore.PushResult, error) {
	normalized, err := backupstore.NormalizeEvents(events)
	if err != nil {
		return backupstore.PushResult{}, err
	}
	if len(normalized) == 0 {
		return backupstore.PushResult{}, nil
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return backupstore.PushResult{}, err
	}
	defer tx.Rollback() //nolint:errcheck
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO advisor_backup_state (subject_hash, last_cursor) VALUES (?, 0)
		ON DUPLICATE KEY UPDATE last_cursor = last_cursor`, subject); err != nil {
		return backupstore.PushResult{}, err
	}
	var cursor uint64
	if err := tx.QueryRowContext(ctx,
		`SELECT last_cursor FROM advisor_backup_state WHERE subject_hash = ? FOR UPDATE`, subject).Scan(&cursor); err != nil {
		return backupstore.PushResult{}, err
	}
	result := backupstore.PushResult{}
	for _, event := range normalized {
		var previous []byte
		err := tx.QueryRowContext(ctx,
			`SELECT event_payload FROM advisor_backup_events WHERE subject_hash = ? AND event_id = ?`,
			subject, []byte(event.ID)).Scan(&previous)
		if err == nil {
			canonical, normalizeErr := backupstore.NormalizePayload(event.ID, previous)
			if normalizeErr != nil {
				return backupstore.PushResult{}, normalizeErr
			}
			if !bytes.Equal(canonical, event.Payload) {
				return backupstore.PushResult{}, backupstore.ErrEventConflict
			}
			result.Duplicates++
			continue
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return backupstore.PushResult{}, err
		}
		if cursor == ^uint64(0) {
			return backupstore.PushResult{}, backupstore.ErrCursorExhausted
		}
		cursor++
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO advisor_backup_events (subject_hash, event_id, cursor, event_payload)
			VALUES (?, ?, ?, ?)`, subject, []byte(event.ID), cursor, []byte(event.Payload)); err != nil {
			return backupstore.PushResult{}, err
		}
		result.Accepted++
	}
	if result.Accepted > 0 {
		if _, err := tx.ExecContext(ctx,
			`UPDATE advisor_backup_state SET last_cursor = ? WHERE subject_hash = ?`, cursor, subject); err != nil {
			return backupstore.PushResult{}, err
		}
	}
	if err := tx.Commit(); err != nil {
		return backupstore.PushResult{}, err
	}
	return result, nil
}

func (s *Store) PullBackupEvents(ctx context.Context, subject []byte, after uint64, limit int) (backupstore.Page, error) {
	if limit < 1 || limit > backupstore.MaxEventsPerBatch {
		return backupstore.Page{}, backupstore.ErrInvalidPageLimit
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT event_id, event_payload, cursor FROM advisor_backup_events
		WHERE subject_hash = ? AND cursor > ? ORDER BY cursor ASC LIMIT ?`,
		subject, after, limit+1)
	if err != nil {
		return backupstore.Page{}, err
	}
	defer rows.Close()
	page := backupstore.Page{NextCursor: after}
	for rows.Next() {
		var id, payload []byte
		var cursor uint64
		if err := rows.Scan(&id, &payload, &cursor); err != nil {
			return backupstore.Page{}, err
		}
		if len(page.Events) == limit {
			page.HasMore = true
			break
		}
		canonical, err := backupstore.NormalizePayload(string(id), payload)
		if err != nil {
			return backupstore.Page{}, err
		}
		page.Events = append(page.Events, backupstore.StoredEvent{
			ID: string(id), Payload: canonical, Cursor: cursor,
		})
		page.NextCursor = cursor
	}
	if err := rows.Err(); err != nil {
		return backupstore.Page{}, err
	}
	return page, nil
}

func (s *Store) month() time.Time {
	n := s.utc()
	return time.Date(n.Year(), n.Month(), 1, 0, 0, 0, 0, time.UTC)
}

// TakeUsage counts one question in this UTC month unless the cap is reached. It is one
// statement, so parallel requests cannot pass the cap together: InnoDB locks the row for the
// UPDATE branch and IF() leaves the count unchanged once it reaches the cap.
//
// RowsAffected tells the outcome (the connection runs with clientFoundRows=false):
// 1 = first question of the month, 2 = count raised, 0 = at the cap, nothing changed.
func (s *Store) TakeUsage(ctx context.Context, subject []byte) (bool, error) {
	if s.monthCap <= 0 {
		return false, nil
	}
	res, err := s.db.ExecContext(ctx,
		`INSERT INTO advisor_usage (subject_hash, month, question_count) VALUES (?, ?, 1)
		 ON DUPLICATE KEY UPDATE question_count = IF(question_count < ?, question_count + 1, question_count)`,
		subject, s.month().Format(dateLayout), s.monthCap)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n > 0, nil
}

func (s *Store) Usage(ctx context.Context, subject []byte) (used int, total int, err error) {
	total = s.monthCap
	if total <= 0 {
		return 0, total, nil
	}
	err = s.db.QueryRowContext(ctx,
		`SELECT question_count FROM advisor_usage WHERE subject_hash = ? AND month = ?`,
		subject, s.month().Format(dateLayout)).Scan(&used)
	if errors.Is(err, sql.ErrNoRows) {
		err = nil
	}
	return used, total, err
}

func (s *Store) RefundUsage(ctx context.Context, subject []byte) error {
	_, err := s.db.ExecContext(ctx,
		`UPDATE advisor_usage SET question_count = GREATEST(question_count - 1, 0)
		  WHERE subject_hash = ? AND month = ?`,
		subject, s.month().Format(dateLayout))
	return err
}

// Cleanup removes dead sessions and usage rows older than 13 months. Run it daily.
func (s *Store) Cleanup(ctx context.Context) error {
	if _, err := s.db.ExecContext(ctx,
		`DELETE FROM sessions WHERE expires_at < ? OR revoked_at IS NOT NULL`, s.utc()); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `DELETE FROM advisor_usage WHERE month < ?`,
		s.month().AddDate(0, -13, 0).Format(dateLayout))
	return err
}
