//go:build integration

package accountstore

import (
	"context"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestOpenSelectsFirestoreForRuntimeLifecycle(t *testing.T) {
	testkit.StartFirestore(t)
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()

	store, err := Open(ctx, &config.Config{
		AccountStore: "firestore", FirestoreProjectID: "demo-advisor",
		SessionTTL: time.Hour, AdvisorMonthCap: 3,
	})
	if err != nil {
		t.Fatalf("open selected Firestore store: %v", err)
	}
	if err := store.Ping(ctx); err != nil {
		t.Fatalf("ping selected store: %v", err)
	}
	if err := store.Cleanup(ctx); err != nil {
		t.Fatalf("cleanup selected store: %v", err)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("close selected store: %v", err)
	}
}
