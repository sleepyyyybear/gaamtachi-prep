// Package accountstore defines the runtime account-store contracts and selects an implementation.
package accountstore

import (
	"context"
	"fmt"

	"github.com/gaamtachi/advisor/internal/backupstore"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/firestore"
	"github.com/gaamtachi/advisor/internal/store"
)

type Accounts interface {
	CreateSession(ctx context.Context, tokenHash, subject []byte, provider string) error
	LookupSession(ctx context.Context, tokenHash []byte) (subject []byte, ok bool, err error)
	RevokeSession(ctx context.Context, tokenHash []byte) error
	SetConsent(ctx context.Context, subject []byte, granted bool) error
	HasConsent(ctx context.Context, subject []byte) (bool, error)
	EraseSubject(ctx context.Context, subject []byte) error
	PushBackupEvents(ctx context.Context, subject []byte, events []backupstore.Event) (backupstore.PushResult, error)
	PullBackupEvents(ctx context.Context, subject []byte, after uint64, limit int) (backupstore.Page, error)
	TakeUsage(ctx context.Context, subject []byte) (bool, error)
	Usage(ctx context.Context, subject []byte) (used int, total int, err error)
	RefundUsage(ctx context.Context, subject []byte) error
}

type RuntimeStore interface {
	Accounts
	Ping(ctx context.Context) error
	Cleanup(ctx context.Context) error
	Close() error
}

// Open initializes only the runtime account store selected in configuration.
func Open(ctx context.Context, cfg *config.Config) (RuntimeStore, error) {
	switch cfg.AccountStore {
	case "mysql":
		s, err := store.Open(ctx, cfg.DatabaseURL, cfg.SessionTTL, cfg.AdvisorMonthCap)
		if err != nil {
			return nil, fmt.Errorf("mysql: %w", err)
		}
		return s, nil
	case "firestore":
		s, err := firestore.Open(ctx, cfg.FirestoreProjectID, cfg.FirestoreDatabaseID, cfg.SessionTTL, cfg.AdvisorMonthCap)
		if err != nil {
			return nil, fmt.Errorf("firestore: %w", err)
		}
		return s, nil
	default:
		return nil, fmt.Errorf("unsupported account store %q", cfg.AccountStore)
	}
}

var _ RuntimeStore = (*store.Store)(nil)
var _ RuntimeStore = (*firestore.Store)(nil)
