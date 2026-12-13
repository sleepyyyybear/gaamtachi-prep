//go:build integration

package store_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/accountstore"
	"github.com/gaamtachi/advisor/internal/backupstore"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/store"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestMySQLPersistence(t *testing.T) {
	dsn := testkit.StartMySQL(t)
	testkit.RunPythonSchemaMigrations(t, dsn)
	testkit.RunPythonSchemaMigrations(t, dsn)
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	runtimeStore, err := accountstore.Open(ctx, &config.Config{
		AccountStore: "mysql", DatabaseURL: dsn, SessionTTL: time.Hour, AdvisorMonthCap: 3,
	})
	if err != nil {
		t.Fatalf("open MySQL through runtime factory: %v", err)
	}
	t.Cleanup(func() {
		if err := runtimeStore.Close(); err != nil {
			t.Errorf("close runtime MySQL store: %v", err)
		}
	})
	if err := runtimeStore.Ping(ctx); err != nil {
		t.Fatalf("ping runtime MySQL store: %v", err)
	}
	if err := runtimeStore.Cleanup(ctx); err != nil {
		t.Fatalf("cleanup runtime MySQL store: %v", err)
	}

	s, err := store.Open(ctx, dsn, time.Hour, 3)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	t.Cleanup(func() {
		if err := s.Close(); err != nil {
			t.Errorf("close store: %v", err)
		}
	})

	var tableCount int
	if err := s.DB().QueryRowContext(ctx, `
		SELECT COUNT(*) FROM information_schema.tables
		WHERE table_schema = DATABASE() AND table_name IN ('advisor_accounts', 'advisor_usage', 'sessions', 'corpus_documents', 'corpus_chunks', 'advisor_backup_state', 'advisor_backup_events')`).Scan(&tableCount); err != nil {
		t.Fatalf("verify migrated tables: %v", err)
	}
	if tableCount != 7 {
		t.Fatalf("migrated table count = %d, want 7", tableCount)
	}

	t.Run("backup event concurrency and erasure", func(t *testing.T) {
		subject := []byte("backup-concurrent-subject")
		const workers = 12
		start := make(chan struct{})
		errs := make(chan error, workers)
		var wg sync.WaitGroup
		for i := 0; i < workers; i++ {
			wg.Add(1)
			go func(i int) {
				defer wg.Done()
				<-start
				shared := backupstore.Event{ID: "shared-event", Payload: json.RawMessage(`{"id":"shared-event","type":"doseTaken"}`)}
				id := fmt.Sprintf("device-event-%d", i)
				unique := backupstore.Event{ID: id, Payload: json.RawMessage(fmt.Sprintf(`{"id":%q,"type":"doseSkipped"}`, id))}
				result, err := s.PushBackupEvents(ctx, subject, []backupstore.Event{shared, unique})
				if err != nil {
					errs <- err
					return
				}
				if result.Accepted != 1 && result.Accepted != 2 {
					errs <- fmt.Errorf("concurrent push accepted %d events, want 1 or 2", result.Accepted)
				}
			}(i)
		}
		close(start)
		wg.Wait()
		close(errs)
		for err := range errs {
			t.Errorf("concurrent backup push: %v", err)
		}

		count := 0
		seen := make(map[string]bool, workers+1)
		var after uint64
		for {
			page, err := s.PullBackupEvents(ctx, subject, after, 5)
			if err != nil {
				t.Fatalf("pull backup page: %v", err)
			}
			for _, event := range page.Events {
				if event.Cursor != uint64(count+1) {
					t.Fatalf("backup cursor = %d, want contiguous cursor %d", event.Cursor, count+1)
				}
				if seen[event.ID] {
					t.Fatalf("backup event %q appeared more than once", event.ID)
				}
				seen[event.ID] = true
				after = event.Cursor
				count++
			}
			if !page.HasMore {
				break
			}
		}
		if count != workers+1 || !seen["shared-event"] {
			t.Fatalf("pulled %d events, want %d unique events", count, workers+1)
		}
		for i := 0; i < workers; i++ {
			if id := fmt.Sprintf("device-event-%d", i); !seen[id] {
				t.Errorf("distinct event %q missing from backup", id)
			}
		}
		retry, err := s.PushBackupEvents(ctx, subject, []backupstore.Event{
			{ID: "shared-event", Payload: json.RawMessage(`{"id":"shared-event","type":"doseTaken"}`)},
		})
		if err != nil || retry.Accepted != 0 || retry.Duplicates != 1 {
			t.Fatalf("retry result = %+v, %v, want one duplicate", retry, err)
		}
		_, err = s.PushBackupEvents(ctx, subject, []backupstore.Event{
			{ID: "shared-event", Payload: json.RawMessage(`{"id":"shared-event","type":"doseSkipped"}`)},
		})
		if !errors.Is(err, backupstore.ErrEventConflict) {
			t.Fatalf("conflicting retry error = %v, want ErrEventConflict", err)
		}
		if err := s.EraseSubject(ctx, subject); err != nil {
			t.Fatalf("erase backup subject: %v", err)
		}
		page, err := s.PullBackupEvents(ctx, subject, 0, 5)
		if err != nil || len(page.Events) != 0 {
			t.Fatalf("backup after erasure = (%d, %v), want no events", len(page.Events), err)
		}
		var stateCount int
		if err := s.DB().QueryRowContext(ctx,
			`SELECT COUNT(*) FROM advisor_backup_state WHERE subject_hash = ?`, subject).Scan(&stateCount); err != nil || stateCount != 0 {
			t.Fatalf("cursor state after erasure = (%d, %v), want none", stateCount, err)
		}
	})

	t.Run("sessions", func(t *testing.T) {
		subject := []byte("session-subject")
		token := []byte("active-session")
		if err := s.CreateSession(ctx, token, subject, "google"); err != nil {
			t.Fatalf("create session: %v", err)
		}
		got, ok, err := s.LookupSession(ctx, token)
		if err != nil {
			t.Fatalf("lookup session: %v", err)
		}
		if !ok || !bytes.Equal(got, subject) {
			t.Fatalf("lookup session = (%q, %t), want (%q, true)", got, ok, subject)
		}
		if err := s.RevokeSession(ctx, token); err != nil {
			t.Fatalf("revoke session: %v", err)
		}
		if _, ok, err := s.LookupSession(ctx, token); err != nil || ok {
			t.Fatalf("lookup revoked session = (%t, %v), want (false, nil)", ok, err)
		}

		expiredToken := []byte("expired-session")
		if err := s.CreateSession(ctx, expiredToken, subject, "apple"); err != nil {
			t.Fatalf("create expiring session: %v", err)
		}
		if _, err := s.DB().ExecContext(ctx, `UPDATE sessions SET expires_at = ? WHERE token_hash = ?`, time.Now().UTC().Add(-time.Minute), expiredToken); err != nil {
			t.Fatalf("expire session: %v", err)
		}
		if _, ok, err := s.LookupSession(ctx, expiredToken); err != nil || ok {
			t.Fatalf("lookup expired session = (%t, %v), want (false, nil)", ok, err)
		}
	})

	t.Run("consent and erasure", func(t *testing.T) {
		subject := []byte("erasure-subject")
		if ok, err := s.HasConsent(ctx, subject); err != nil || ok {
			t.Fatalf("initial consent = (%t, %v), want (false, nil)", ok, err)
		}
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("grant consent: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || !ok {
			t.Fatalf("granted consent = (%t, %v), want (true, nil)", ok, err)
		}
		if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
			t.Fatalf("take usage before withdrawal = (%t, %v), want (true, nil)", ok, err)
		}
		if err := s.SetConsent(ctx, subject, false); err != nil {
			t.Fatalf("withdraw consent: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || ok {
			t.Fatalf("withdrawn consent = (%t, %v), want (false, nil)", ok, err)
		}
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("regrant consent: %v", err)
		}
		if got := usageCount(t, ctx, s, subject); got != 1 {
			t.Fatalf("usage after consent is regranted = %d, want 1", got)
		}

		token := []byte("erasure-session")
		if err := s.CreateSession(ctx, token, subject, "google"); err != nil {
			t.Fatalf("create session for erasure: %v", err)
		}
		if err := s.EraseSubject(ctx, subject); err != nil {
			t.Fatalf("erase subject: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || ok {
			t.Fatalf("consent after erasure = (%t, %v), want (false, nil)", ok, err)
		}
		if _, ok, err := s.LookupSession(ctx, token); err != nil || ok {
			t.Fatalf("session after erasure = (%t, %v), want (false, nil)", ok, err)
		}
		if got := usageCount(t, ctx, s, subject); got != 0 {
			t.Fatalf("usage after erasure = %d, want 0", got)
		}
	})

	t.Run("usage cap and refunds", func(t *testing.T) {
		subject := []byte("usage-subject")
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("grant consent: %v", err)
		}
		for i := 1; i <= 3; i++ {
			if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
				t.Fatalf("take usage %d = (%t, %v), want (true, nil)", i, ok, err)
			}
		}
		if ok, err := s.TakeUsage(ctx, subject); err != nil || ok {
			t.Fatalf("take usage at cap = (%t, %v), want (false, nil)", ok, err)
		}
		if got := usageCount(t, ctx, s, subject); got != 3 {
			t.Fatalf("usage at cap = %d, want 3", got)
		}
		if used, total, err := s.Usage(ctx, subject); err != nil || used != 3 || total != 3 {
			t.Fatalf("usage counters = (%d, %d, %v), want (3, 3, nil)", used, total, err)
		}
		if err := s.RefundUsage(ctx, subject); err != nil {
			t.Fatalf("refund usage: %v", err)
		}
		if got := usageCount(t, ctx, s, subject); got != 2 {
			t.Fatalf("usage after refund = %d, want 2", got)
		}
		for i := 0; i < 4; i++ {
			if err := s.RefundUsage(ctx, subject); err != nil {
				t.Fatalf("refund usage to zero: %v", err)
			}
		}
		if got := usageCount(t, ctx, s, subject); got != 0 {
			t.Fatalf("usage after repeated refunds = %d, want 0", got)
		}
	})

	t.Run("zero cap", func(t *testing.T) {
		zeroCapStore, err := store.Open(ctx, dsn, time.Hour, 0)
		if err != nil {
			t.Fatalf("open zero-cap store: %v", err)
		}
		t.Cleanup(func() {
			if err := zeroCapStore.Close(); err != nil {
				t.Errorf("close zero-cap store: %v", err)
			}
		})
		subject := []byte("zero-cap-subject")
		if err := zeroCapStore.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("grant consent: %v", err)
		}
		if ok, err := zeroCapStore.TakeUsage(ctx, subject); err != nil || ok {
			t.Fatalf("take usage at zero cap = (%t, %v), want (false, nil)", ok, err)
		}
		if got := usageCount(t, ctx, zeroCapStore, subject); got != 0 {
			t.Fatalf("usage at zero cap = %d, want 0", got)
		}
	})

	t.Run("concurrent requests at cap boundary", func(t *testing.T) {
		subject := []byte("concurrent-subject")
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("grant consent: %v", err)
		}
		for i := 0; i < 2; i++ {
			if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
				t.Fatalf("prime usage %d = (%t, %v), want (true, nil)", i, ok, err)
			}
		}

		const workers = 24
		results := make(chan bool, workers)
		errors := make(chan error, workers)
		var wg sync.WaitGroup
		for i := 0; i < workers; i++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				accepted, err := s.TakeUsage(ctx, subject)
				if err != nil {
					errors <- err
					return
				}
				results <- accepted
			}()
		}
		wg.Wait()
		close(results)
		close(errors)
		for err := range errors {
			t.Errorf("concurrent take usage: %v", err)
		}
		accepted := 0
		for ok := range results {
			if ok {
				accepted++
			}
		}
		if accepted != 1 {
			t.Fatalf("accepted concurrent requests = %d, want 1", accepted)
		}
		if got := usageCount(t, ctx, s, subject); got != 3 {
			t.Fatalf("usage after concurrent requests = %d, want cap 3", got)
		}
	})
}

func usageCount(t *testing.T, ctx context.Context, s *store.Store, subject []byte) int {
	t.Helper()
	month := time.Now().UTC()
	month = time.Date(month.Year(), month.Month(), 1, 0, 0, 0, 0, time.UTC)
	var count int
	err := s.DB().QueryRowContext(ctx, `
		SELECT COALESCE((SELECT question_count FROM advisor_usage WHERE subject_hash = ? AND month = ?), 0)`,
		subject, month).Scan(&count)
	if err != nil {
		t.Fatalf("query usage count for %q: %v", subject, err)
	}
	return count
}
