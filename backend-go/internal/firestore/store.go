// Package firestore implements the runtime account store on Google Cloud Firestore.
package firestore

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"time"

	"cloud.google.com/go/firestore"
	"github.com/gaamtachi/advisor/internal/backupstore"
	"google.golang.org/api/iterator"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	accountsCollection      = "advisor_accounts"
	sessionsCollection      = "advisor_sessions"
	usageCollection         = "advisor_usage"
	activitiesCollection    = "user_activities"
	activityStateCollection = "user_activity_state"
	deletionBatchSize       = 400
	monthLayout             = "2006-01"
)

type Store struct {
	client     *firestore.Client
	sessionTTL time.Duration
	monthCap   int
	now        func() time.Time
}

// Open uses Application Default Credentials, or the Firestore emulator when its standard
// FIRESTORE_EMULATOR_HOST environment variable is set.
func Open(ctx context.Context, projectID, databaseID string, sessionTTL time.Duration, monthlyCap int) (*Store, error) {
	if projectID == "" {
		return nil, errors.New("Firestore project ID is required")
	}
	var (
		client *firestore.Client
		err    error
	)
	if databaseID == "" {
		client, err = firestore.NewClient(ctx, projectID)
	} else {
		client, err = firestore.NewClientWithDatabase(ctx, projectID, databaseID)
	}
	if err != nil {
		return nil, err
	}
	s := &Store{client: client, sessionTTL: sessionTTL, monthCap: monthlyCap, now: time.Now}
	if err := s.Ping(ctx); err != nil {
		_ = client.Close()
		return nil, fmt.Errorf("cannot reach Firestore: %w", err)
	}
	return s, nil
}

func (s *Store) Close() error { return s.client.Close() }

func (s *Store) Ping(ctx context.Context) error {
	it := s.client.Collection(accountsCollection).Limit(1).Documents(ctx)
	defer it.Stop()
	_, err := it.Next()
	if errors.Is(err, iterator.Done) {
		return nil
	}
	return err
}

func (s *Store) utc() time.Time { return s.now().UTC() }

func (s *Store) accountRef(subject []byte) *firestore.DocumentRef {
	return s.client.Collection(accountsCollection).Doc(hex.EncodeToString(subject))
}

func (s *Store) sessionRef(tokenHash []byte) *firestore.DocumentRef {
	return s.client.Collection(sessionsCollection).Doc(hex.EncodeToString(tokenHash))
}

func (s *Store) month() time.Time {
	now := s.utc()
	return time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
}

func usageDocumentID(subject []byte, month time.Time) string {
	return hex.EncodeToString(subject) + "_" + month.Format(monthLayout)
}

func (s *Store) usageRef(subject []byte, month time.Time) *firestore.DocumentRef {
	return s.client.Collection(usageCollection).Doc(usageDocumentID(subject, month))
}

func (s *Store) activityRef(subject []byte, eventID string) *firestore.DocumentRef {
	key := make([]byte, 0, len(subject)+1+len(eventID))
	key = append(key, subject...)
	key = append(key, 0)
	key = append(key, eventID...)
	digest := sha256.Sum256(key)
	return s.client.Collection(activitiesCollection).Doc(hex.EncodeToString(digest[:]))
}

func (s *Store) activityStateRef(subject []byte) *firestore.DocumentRef {
	return s.client.Collection(activityStateCollection).Doc(hex.EncodeToString(subject))
}

func (s *Store) CreateSession(ctx context.Context, tokenHash, subject []byte, provider string) error {
	now := s.utc()
	_, err := s.sessionRef(tokenHash).Set(ctx, map[string]interface{}{
		"subjectHash": append([]byte(nil), subject...),
		"provider":    provider,
		"expiresAt":   now.Add(s.sessionTTL),
		"revoked":     false,
	})
	return err
}

type sessionRecord struct {
	SubjectHash []byte    `firestore:"subjectHash"`
	Provider    string    `firestore:"provider"`
	ExpiresAt   time.Time `firestore:"expiresAt"`
	Revoked     bool      `firestore:"revoked"`
}

func (s *Store) LookupSession(ctx context.Context, tokenHash []byte) ([]byte, bool, error) {
	var subject []byte
	found := false
	err := s.client.RunTransaction(ctx, func(_ context.Context, tx *firestore.Transaction) error {
		subject = nil
		found = false
		snap, err := tx.Get(s.sessionRef(tokenHash))
		if status.Code(err) == codes.NotFound {
			return nil
		}
		if err != nil {
			return err
		}
		var session sessionRecord
		if err := snap.DataTo(&session); err != nil {
			return err
		}
		now := s.utc()
		if session.Revoked || !session.ExpiresAt.After(now) {
			return nil
		}
		subject = append([]byte(nil), session.SubjectHash...)
		found = true
		nextExpiry := now.Add(s.sessionTTL)
		if nextExpiry.Sub(session.ExpiresAt) > time.Minute {
			return tx.Update(s.sessionRef(tokenHash), []firestore.Update{{Path: "expiresAt", Value: nextExpiry}})
		}
		return nil
	}, firestore.MaxAttempts(10))
	return subject, found, err
}

func (s *Store) RevokeSession(ctx context.Context, tokenHash []byte) error {
	return s.client.RunTransaction(ctx, func(_ context.Context, tx *firestore.Transaction) error {
		ref := s.sessionRef(tokenHash)
		_, err := tx.Get(ref)
		if status.Code(err) == codes.NotFound {
			return nil
		}
		if err != nil {
			return err
		}
		return tx.Update(ref, []firestore.Update{
			{Path: "revoked", Value: true},
			{Path: "revokedAt", Value: s.utc()},
		})
	})
}

func (s *Store) SetConsent(ctx context.Context, subject []byte, granted bool) error {
	var consentAt interface{}
	if granted {
		consentAt = s.utc()
	}
	_, err := s.accountRef(subject).Set(ctx, map[string]interface{}{
		"subjectHash": append([]byte(nil), subject...),
		"consentAt":   consentAt,
	}, firestore.MergeAll)
	return err
}

func (s *Store) HasConsent(ctx context.Context, subject []byte) (bool, error) {
	snap, err := s.accountRef(subject).Get(ctx)
	if status.Code(err) == codes.NotFound {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	consentAt, err := snap.DataAt("consentAt")
	if err != nil {
		return false, err
	}
	return consentAt != nil, nil
}

func (s *Store) EraseSubject(ctx context.Context, subject []byte) error {
	if _, err := s.accountRef(subject).Delete(ctx); err != nil {
		return err
	}
	if err := s.deleteBySubject(ctx, sessionsCollection, subject); err != nil {
		return fmt.Errorf("delete subject sessions: %w", err)
	}
	if err := s.deleteBySubject(ctx, usageCollection, subject); err != nil {
		return fmt.Errorf("delete subject usage: %w", err)
	}
	if err := s.deleteBySubject(ctx, activitiesCollection, subject); err != nil {
		return fmt.Errorf("delete subject backup events: %w", err)
	}
	if _, err := s.activityStateRef(subject).Delete(ctx); err != nil {
		return fmt.Errorf("delete subject backup cursor state: %w", err)
	}
	return nil
}

func (s *Store) PushBackupEvents(ctx context.Context, subject []byte, events []backupstore.Event) (backupstore.PushResult, error) {
	normalized, err := backupstore.NormalizeEvents(events)
	if err != nil {
		return backupstore.PushResult{}, err
	}
	if len(normalized) == 0 {
		return backupstore.PushResult{}, nil
	}
	stateRef := s.activityStateRef(subject)
	refs := make(map[string]*firestore.DocumentRef, len(normalized))
	for _, event := range normalized {
		refs[event.ID] = s.activityRef(subject, event.ID)
	}
	result := backupstore.PushResult{}
	err = s.client.RunTransaction(ctx, func(_ context.Context, tx *firestore.Transaction) error {
		result = backupstore.PushResult{}
		stateSnapshot, err := tx.Get(stateRef)
		stateExists := err == nil
		if status.Code(err) == codes.NotFound {
			err = nil
		}
		if err != nil {
			return err
		}
		var sequence int64
		if stateExists {
			value, err := stateSnapshot.DataAt("lastCursor")
			if err != nil {
				return err
			}
			sequence, err = firestoreInteger(value)
			if err != nil || sequence < 0 {
				return fmt.Errorf("invalid backup cursor state")
			}
		}

		existing := make(map[string]json.RawMessage, len(refs))
		for id, ref := range refs {
			snapshot, err := tx.Get(ref)
			if status.Code(err) == codes.NotFound {
				continue
			}
			if err != nil {
				return err
			}
			storedID, err := snapshot.DataAt("eventId")
			if err != nil || storedID != id {
				return fmt.Errorf("invalid stored backup event")
			}
			storedSubject, err := snapshot.DataAt("subjectHash")
			if err != nil {
				return fmt.Errorf("invalid stored backup event")
			}
			storedSubjectBytes, ok := storedSubject.([]byte)
			if !ok || !bytes.Equal(storedSubjectBytes, subject) {
				return fmt.Errorf("invalid stored backup event")
			}
			storedPayload, err := snapshot.DataAt("eventJSON")
			if err != nil {
				return err
			}
			payloadJSON, ok := storedPayload.(string)
			if !ok {
				return fmt.Errorf("invalid stored backup event")
			}
			canonical, err := backupstore.NormalizePayload(id, []byte(payloadJSON))
			if err != nil {
				return fmt.Errorf("invalid stored backup event: %w", err)
			}
			existing[id] = canonical
		}
		if !stateExists && len(existing) > 0 {
			return fmt.Errorf("backup events exist without cursor state")
		}

		created := make(map[string]bool, len(normalized))
		for _, event := range normalized {
			if previous, ok := existing[event.ID]; ok {
				if !bytes.Equal(previous, event.Payload) {
					return backupstore.ErrEventConflict
				}
				result.Duplicates++
				continue
			}
			if created[event.ID] {
				result.Duplicates++
				continue
			}
			if sequence == math.MaxInt64 {
				return backupstore.ErrCursorExhausted
			}
			sequence++
			payload, err := backupstore.FirestorePayload(event.Payload)
			if err != nil {
				return err
			}
			if err := tx.Create(refs[event.ID], map[string]interface{}{
				"subjectHash": append([]byte(nil), subject...),
				"eventId":     event.ID,
				"cursor":      sequence,
				"event":       payload,
				"eventJSON":   string(event.Payload),
				"createdAt":   s.utc(),
			}); err != nil {
				return err
			}
			created[event.ID] = true
			result.Accepted++
		}
		if result.Accepted == 0 {
			return nil
		}
		state := map[string]interface{}{
			"subjectHash": append([]byte(nil), subject...),
			"lastCursor":  sequence,
			"updatedAt":   s.utc(),
		}
		if stateExists {
			return tx.Update(stateRef, []firestore.Update{
				{Path: "lastCursor", Value: sequence},
				{Path: "updatedAt", Value: state["updatedAt"]},
			})
		}
		return tx.Create(stateRef, state)
	}, firestore.MaxAttempts(10))
	if err != nil {
		return backupstore.PushResult{}, err
	}
	return result, nil
}

func (s *Store) PullBackupEvents(ctx context.Context, subject []byte, after uint64, limit int) (backupstore.Page, error) {
	if limit < 1 || limit > backupstore.MaxEventsPerBatch {
		return backupstore.Page{}, backupstore.ErrInvalidPageLimit
	}
	if after > math.MaxInt64 {
		return backupstore.Page{}, backupstore.ErrCursorOutOfRange
	}
	docs, err := s.client.Collection(activitiesCollection).
		Where("subjectHash", "==", subject).
		Where("cursor", ">", int64(after)).
		OrderBy("cursor", firestore.Asc).
		Limit(limit + 1).
		Documents(ctx).GetAll()
	if err != nil {
		return backupstore.Page{}, err
	}
	page := backupstore.Page{NextCursor: after}
	if len(docs) > limit {
		page.HasMore = true
		docs = docs[:limit]
	}
	for _, doc := range docs {
		id, err := doc.DataAt("eventId")
		if err != nil {
			return backupstore.Page{}, err
		}
		eventID, ok := id.(string)
		if !ok {
			return backupstore.Page{}, fmt.Errorf("invalid stored backup event ID")
		}
		cursorValue, err := doc.DataAt("cursor")
		if err != nil {
			return backupstore.Page{}, err
		}
		cursor, err := firestoreInteger(cursorValue)
		if err != nil || cursor <= 0 {
			return backupstore.Page{}, fmt.Errorf("invalid stored backup event cursor")
		}
		payloadValue, err := doc.DataAt("eventJSON")
		if err != nil {
			return backupstore.Page{}, err
		}
		payloadJSON, ok := payloadValue.(string)
		if !ok {
			return backupstore.Page{}, fmt.Errorf("invalid stored backup event JSON")
		}
		payload, err := backupstore.NormalizePayload(eventID, []byte(payloadJSON))
		if err != nil {
			return backupstore.Page{}, err
		}
		page.Events = append(page.Events, backupstore.StoredEvent{
			ID: eventID, Payload: payload, Cursor: uint64(cursor),
		})
		page.NextCursor = uint64(cursor)
	}
	return page, nil
}

func firestoreInteger(value interface{}) (int64, error) {
	switch value := value.(type) {
	case int64:
		return value, nil
	case int:
		return int64(value), nil
	case float64:
		if value == math.Trunc(value) && value >= math.MinInt64 && value <= math.MaxInt64 {
			return int64(value), nil
		}
	}
	return 0, fmt.Errorf("invalid integer value in backup data")
}

func (s *Store) deleteBySubject(ctx context.Context, collection string, subject []byte) error {
	query := s.client.Collection(collection).Where("subjectHash", "==", subject)
	return s.deleteQuery(ctx, query)
}

func (s *Store) deleteQuery(ctx context.Context, query firestore.Query) error {
	for {
		docs, err := query.Limit(deletionBatchSize).Documents(ctx).GetAll()
		if err != nil {
			return err
		}
		if len(docs) == 0 {
			return nil
		}
		batch := s.client.Batch()
		for _, doc := range docs {
			batch.Delete(doc.Ref)
		}
		if _, err := batch.Commit(ctx); err != nil {
			return err
		}
	}
}

func (s *Store) TakeUsage(ctx context.Context, subject []byte) (bool, error) {
	if s.monthCap <= 0 {
		return false, nil
	}
	month := s.month()
	ref := s.usageRef(subject, month)
	accepted := false
	err := s.client.RunTransaction(ctx, func(_ context.Context, tx *firestore.Transaction) error {
		accepted = false
		snap, err := tx.Get(ref)
		if status.Code(err) == codes.NotFound {
			accepted = true
			return tx.Set(ref, map[string]interface{}{
				"subjectHash":   append([]byte(nil), subject...),
				"month":         month,
				"questionCount": int64(1),
			})
		}
		if err != nil {
			return err
		}
		var usage usageRecord
		if err := snap.DataTo(&usage); err != nil {
			return err
		}
		if usage.QuestionCount >= int64(s.monthCap) {
			return nil
		}
		accepted = true
		return tx.Update(ref, []firestore.Update{{Path: "questionCount", Value: usage.QuestionCount + 1}})
	}, firestore.MaxAttempts(10))
	return accepted, err
}

func (s *Store) Usage(ctx context.Context, subject []byte) (int, int, error) {
	total := s.monthCap
	if total <= 0 {
		return 0, total, nil
	}
	snap, err := s.usageRef(subject, s.month()).Get(ctx)
	if status.Code(err) == codes.NotFound {
		return 0, total, nil
	}
	if err != nil {
		return 0, total, err
	}
	if !snap.Exists() {
		return 0, total, nil
	}
	var usage usageRecord
	if err := snap.DataTo(&usage); err != nil {
		return 0, total, err
	}
	return int(usage.QuestionCount), total, nil
}

type usageRecord struct {
	SubjectHash   []byte    `firestore:"subjectHash"`
	Month         time.Time `firestore:"month"`
	QuestionCount int64     `firestore:"questionCount"`
}

func (s *Store) RefundUsage(ctx context.Context, subject []byte) error {
	ref := s.usageRef(subject, s.month())
	return s.client.RunTransaction(ctx, func(_ context.Context, tx *firestore.Transaction) error {
		snap, err := tx.Get(ref)
		if status.Code(err) == codes.NotFound {
			return nil
		}
		if err != nil {
			return err
		}
		var usage usageRecord
		if err := snap.DataTo(&usage); err != nil {
			return err
		}
		count := usage.QuestionCount - 1
		if count < 0 {
			count = 0
		}
		return tx.Update(ref, []firestore.Update{{Path: "questionCount", Value: count}})
	})
}

func (s *Store) Cleanup(ctx context.Context) error {
	now := s.utc()
	expired := s.client.Collection(sessionsCollection).Where("expiresAt", "<", now)
	if err := s.deleteQuery(ctx, expired); err != nil {
		return fmt.Errorf("delete expired sessions: %w", err)
	}
	revoked := s.client.Collection(sessionsCollection).Where("revoked", "==", true)
	if err := s.deleteQuery(ctx, revoked); err != nil {
		return fmt.Errorf("delete revoked sessions: %w", err)
	}
	retentionCutoff := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -13, 0)
	oldUsage := s.client.Collection(usageCollection).Where("month", "<", retentionCutoff)
	if err := s.deleteQuery(ctx, oldUsage); err != nil {
		return fmt.Errorf("delete expired usage: %w", err)
	}
	return nil
}
