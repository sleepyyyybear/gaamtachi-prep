//go:build integration

package firestore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"cloud.google.com/go/firestore"
	"github.com/gaamtachi/advisor/internal/backupstore"
	"github.com/gaamtachi/advisor/internal/testkit"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func TestFirestoreRuntimeStore(t *testing.T) {
	testkit.StartFirestore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()

	s, err := Open(ctx, "demo-advisor", "", time.Hour, 3)
	if err != nil {
		t.Fatalf("open Firestore store: %v", err)
	}
	t.Cleanup(func() {
		if err := s.Close(); err != nil {
			t.Errorf("close Firestore store: %v", err)
		}
	})
	if err := s.Ping(ctx); err != nil {
		t.Fatalf("ping Firestore: %v", err)
	}

	now := time.Date(2026, time.June, 15, 12, 0, 0, 0, time.UTC)
	s.now = func() time.Time { return now }

	t.Run("sessions expire, renew, and revoke", func(t *testing.T) {
		subject := []byte("hashed-session-subject")
		tokenHash := []byte("hashed-session-token")
		if err := s.CreateSession(ctx, tokenHash, subject, "google"); err != nil {
			t.Fatalf("create session: %v", err)
		}
		originalExpiry := now.Add(time.Hour)
		if got, ok, err := s.LookupSession(ctx, tokenHash); err != nil || !ok || string(got) != string(subject) {
			t.Fatalf("lookup session = (%q, %t, %v), want subject and true", got, ok, err)
		}
		var session sessionRecord
		if err := getRecord(ctx, s.sessionRef(tokenHash), &session); err != nil {
			t.Fatalf("read session: %v", err)
		}
		if !session.ExpiresAt.Equal(originalExpiry) {
			t.Fatalf("session expiry = %s, want throttled expiry %s", session.ExpiresAt, originalExpiry)
		}

		now = now.Add(2 * time.Minute)
		if _, ok, err := s.LookupSession(ctx, tokenHash); err != nil || !ok {
			t.Fatalf("renew session lookup = (%t, %v), want true", ok, err)
		}
		if err := getRecord(ctx, s.sessionRef(tokenHash), &session); err != nil {
			t.Fatalf("read renewed session: %v", err)
		}
		if want := now.Add(time.Hour); !session.ExpiresAt.Equal(want) {
			t.Fatalf("renewed expiry = %s, want %s", session.ExpiresAt, want)
		}

		now = session.ExpiresAt.Add(time.Nanosecond)
		if _, ok, err := s.LookupSession(ctx, tokenHash); err != nil || ok {
			t.Fatalf("expired session lookup = (%t, %v), want false", ok, err)
		}
		revokedToken := []byte("another-hashed-session-token")
		if err := s.CreateSession(ctx, revokedToken, subject, "apple"); err != nil {
			t.Fatalf("create session for revocation: %v", err)
		}
		if err := s.RevokeSession(ctx, revokedToken); err != nil {
			t.Fatalf("revoke session: %v", err)
		}
		if _, ok, err := s.LookupSession(ctx, revokedToken); err != nil || ok {
			t.Fatalf("revoked session lookup = (%t, %v), want false", ok, err)
		}
	})

	t.Run("consent withdrawal retains usage", func(t *testing.T) {
		subject := []byte("hashed-consent-subject")
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("grant consent: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || !ok {
			t.Fatalf("consent after grant = (%t, %v), want true", ok, err)
		}
		if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
			t.Fatalf("take usage = (%t, %v), want true", ok, err)
		}
		if used, total, err := s.Usage(ctx, subject); err != nil || used != 1 || total != 3 {
			t.Fatalf("usage counters = (%d, %d, %v), want (1, 3, nil)", used, total, err)
		}
		if err := s.SetConsent(ctx, subject, false); err != nil {
			t.Fatalf("withdraw consent: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || ok {
			t.Fatalf("consent after withdrawal = (%t, %v), want false", ok, err)
		}
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("regrant consent: %v", err)
		}
		var usage usageRecord
		if err := getRecord(ctx, s.usageRef(subject, s.month()), &usage); err != nil {
			t.Fatalf("read usage after regrant: %v", err)
		}
		if usage.QuestionCount != 1 {
			t.Fatalf("usage after consent regrant = %d, want 1", usage.QuestionCount)
		}
	})

	t.Run("concurrent usage remains within cap and refunds", func(t *testing.T) {
		subject := []byte("hashed-concurrent-subject")
		const requests = 24
		start := make(chan struct{})
		var wg sync.WaitGroup
		var accepted atomic.Int32
		errCh := make(chan error, requests)
		for i := 0; i < requests; i++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				ok, err := s.TakeUsage(ctx, subject)
				if err != nil {
					errCh <- err
					return
				}
				if ok {
					accepted.Add(1)
				}
			}()
		}
		close(start)
		wg.Wait()
		close(errCh)
		for err := range errCh {
			t.Errorf("concurrent TakeUsage: %v", err)
		}
		if got := accepted.Load(); got != 3 {
			t.Fatalf("accepted concurrent requests = %d, want cap 3", got)
		}
		if err := s.RefundUsage(ctx, subject); err != nil {
			t.Fatalf("refund usage: %v", err)
		}
		if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
			t.Fatalf("take usage after refund = (%t, %v), want true", ok, err)
		}
		if ok, err := s.TakeUsage(ctx, subject); err != nil || ok {
			t.Fatalf("take usage at cap = (%t, %v), want false", ok, err)
		}
	})

	t.Run("backup event concurrency, paging, and erasure", func(t *testing.T) {
		subject := []byte("hashed-backup-subject")
		emptyPage, err := s.PullBackupEvents(ctx, subject, 0, backupstore.MaxEventsPerBatch)
		if err != nil || len(emptyPage.Events) != 0 || emptyPage.NextCursor != 0 || emptyPage.HasMore {
			t.Fatalf("pull before any backup event = (%+v, %v), want empty page", emptyPage, err)
		}

		const workers = 10
		start := make(chan struct{})
		errs := make(chan error, workers)
		var wg sync.WaitGroup
		for i := 0; i < workers; i++ {
			wg.Add(1)
			go func(i int) {
				defer wg.Done()
				<-start
				shared := backupstore.Event{ID: "shared-event", Payload: json.RawMessage(`{"id":"shared-event","type":"doseTaken","fractional":1.0}`)}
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

		var after uint64
		count := 0
		seen := make(map[string]bool, workers+1)
		for {
			page, err := s.PullBackupEvents(ctx, subject, after, 4)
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
			{ID: "shared-event", Payload: json.RawMessage(`{"id":"shared-event","type":"doseTaken","fractional":1.0}`)},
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
			t.Fatalf("erase subject backup: %v", err)
		}
		if _, err := s.activityStateRef(subject).Get(ctx); status.Code(err) != codes.NotFound {
			t.Fatalf("backup state after erasure = %v, want not found", err)
		}
		page, err := s.PullBackupEvents(ctx, subject, 0, 4)
		if err != nil || len(page.Events) != 0 {
			t.Fatalf("backup after erasure = (%d, %v), want no events", len(page.Events), err)
		}
	})

	t.Run("usage month keys use UTC", func(t *testing.T) {
		subject := []byte("hashed-utc-subject")
		now = time.Date(2026, time.April, 1, 0, 30, 0, 0, time.FixedZone("test-zone", 2*60*60))
		if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
			t.Fatalf("take usage before UTC month boundary = (%t, %v), want true", ok, err)
		}
		march := time.Date(2026, time.March, 1, 0, 0, 0, 0, time.UTC)
		var marchUsage usageRecord
		if err := getRecord(ctx, s.usageRef(subject, march), &marchUsage); err != nil {
			t.Fatalf("read March UTC usage: %v", err)
		}
		now = time.Date(2026, time.April, 1, 1, 0, 0, 0, time.UTC)
		if ok, err := s.TakeUsage(ctx, subject); err != nil || !ok {
			t.Fatalf("take usage in April UTC = (%t, %v), want true", ok, err)
		}
		april := time.Date(2026, time.April, 1, 0, 0, 0, 0, time.UTC)
		var aprilUsage usageRecord
		if err := getRecord(ctx, s.usageRef(subject, april), &aprilUsage); err != nil {
			t.Fatalf("read April UTC usage: %v", err)
		}
		if marchUsage.QuestionCount != 1 || aprilUsage.QuestionCount != 1 {
			t.Fatalf("UTC usage counts = March %d, April %d, want 1 each", marchUsage.QuestionCount, aprilUsage.QuestionCount)
		}
	})

	t.Run("erasure completes across batches and retries", func(t *testing.T) {
		subject := []byte("hashed-erasure-subject")
		otherSubject := []byte("other-hashed-subject")
		if err := s.SetConsent(ctx, subject, true); err != nil {
			t.Fatalf("create account: %v", err)
		}
		if err := s.CreateSession(ctx, []byte("other-session-token"), otherSubject, "google"); err != nil {
			t.Fatalf("create unrelated session: %v", err)
		}
		writeDocuments(t, ctx, s.client, sessionsCollection, 405, func(i int) (string, map[string]interface{}) {
			return fmt.Sprintf("erasure-session-%04d", i), map[string]interface{}{
				"subjectHash": subject, "provider": "google", "expiresAt": now.Add(time.Hour), "revoked": false,
			}
		})
		writeDocuments(t, ctx, s.client, usageCollection, 401, func(i int) (string, map[string]interface{}) {
			return fmt.Sprintf("erasure-usage-%04d", i), map[string]interface{}{
				"subjectHash": subject, "month": time.Date(2026, time.June, 1, 0, 0, 0, 0, time.UTC), "questionCount": int64(1),
			}
		})
		if err := s.EraseSubject(ctx, subject); err != nil {
			t.Fatalf("erase subject: %v", err)
		}
		if err := s.EraseSubject(ctx, subject); err != nil {
			t.Fatalf("retry subject erasure: %v", err)
		}
		if ok, err := s.HasConsent(ctx, subject); err != nil || ok {
			t.Fatalf("consent after erasure = (%t, %v), want false", ok, err)
		}
		for _, collection := range []string{sessionsCollection, usageCollection} {
			docs, err := s.client.Collection(collection).Where("subjectHash", "==", subject).Limit(1).Documents(ctx).GetAll()
			if err != nil || len(docs) != 0 {
				t.Fatalf("matching %s docs after erasure = %d, %v, want none", collection, len(docs), err)
			}
		}
		if _, ok, err := s.LookupSession(ctx, []byte("other-session-token")); err != nil || !ok {
			t.Fatalf("unrelated session after erasure = (%t, %v), want true", ok, err)
		}
	})

	t.Run("cleanup removes expired and revoked sessions and old usage", func(t *testing.T) {
		now = time.Date(2026, time.June, 15, 12, 0, 0, 0, time.UTC)
		expiredToken := []byte("cleanup-expired-token")
		revokedToken := []byte("cleanup-revoked-token")
		if err := s.CreateSession(ctx, expiredToken, []byte("cleanup-subject"), "google"); err != nil {
			t.Fatalf("create expiring session: %v", err)
		}
		if err := s.CreateSession(ctx, revokedToken, []byte("cleanup-subject"), "apple"); err != nil {
			t.Fatalf("create revoked session: %v", err)
		}
		if err := s.RevokeSession(ctx, revokedToken); err != nil {
			t.Fatalf("revoke session: %v", err)
		}
		now = now.Add(2 * time.Hour)
		writeDocuments(t, ctx, s.client, usageCollection, 3, func(i int) (string, map[string]interface{}) {
			months := []time.Time{
				time.Date(2025, time.April, 1, 0, 0, 0, 0, time.UTC),
				time.Date(2025, time.May, 1, 0, 0, 0, 0, time.UTC),
				time.Date(2025, time.June, 1, 0, 0, 0, 0, time.UTC),
			}
			return fmt.Sprintf("cleanup-usage-%d", i), map[string]interface{}{
				"subjectHash": []byte(fmt.Sprintf("cleanup-subject-%d", i)), "month": months[i], "questionCount": int64(1),
			}
		})
		if err := s.Cleanup(ctx); err != nil {
			t.Fatalf("cleanup: %v", err)
		}
		for _, token := range [][]byte{expiredToken, revokedToken} {
			if _, ok, err := s.LookupSession(ctx, token); err != nil || ok {
				t.Errorf("lookup cleaned session = (%t, %v), want false", ok, err)
			}
		}
		for _, tc := range []struct {
			id      string
			present bool
		}{{"cleanup-usage-0", false}, {"cleanup-usage-1", true}, {"cleanup-usage-2", true}} {
			_, err := s.client.Collection(usageCollection).Doc(tc.id).Get(ctx)
			present := err == nil
			if present != tc.present {
				t.Errorf("usage %s present = %t, want %t (err %v)", tc.id, present, tc.present, err)
			}
		}
	})
}

func getRecord(ctx context.Context, ref *firestore.DocumentRef, dst interface{}) error {
	snap, err := ref.Get(ctx)
	if err != nil {
		return err
	}
	return snap.DataTo(dst)
}

func writeDocuments(t *testing.T, ctx context.Context, client *firestore.Client, collection string, count int, document func(int) (string, map[string]interface{})) {
	t.Helper()
	batch := client.Batch()
	queued := 0
	commit := func() {
		t.Helper()
		if queued == 0 {
			return
		}
		if _, err := batch.Commit(ctx); err != nil {
			t.Fatalf("write %s batch: %v", collection, err)
		}
		batch = client.Batch()
		queued = 0
	}
	for i := 0; i < count; i++ {
		id, data := document(i)
		batch.Set(client.Collection(collection).Doc(id), data)
		queued++
		if queued == deletionBatchSize {
			commit()
		}
	}
	commit()
}
