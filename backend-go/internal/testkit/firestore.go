//go:build integration

package testkit

import (
	"context"
	"net"
	"testing"
	"time"

	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/wait"
)

func StartFirestore(t *testing.T) {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()

	container, err := testcontainers.Run(ctx, "gcr.io/google.com/cloudsdktool/google-cloud-cli:emulators",
		testcontainers.WithExposedPorts("8080/tcp"),
		testcontainers.WithCmd("gcloud", "emulators", "firestore", "start", "--host-port=0.0.0.0:8080", "--project=demo-advisor", "--quiet"),
		testcontainers.WithWaitStrategy(
			wait.ForListeningPort("8080/tcp").WithStartupTimeout(4*time.Minute),
		),
	)
	if container != nil {
		t.Cleanup(func() {
			terminateCtx, terminateCancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer terminateCancel()
			if err := container.Terminate(terminateCtx); err != nil {
				t.Errorf("terminate Firestore emulator: %v", err)
			}
		})
	}
	if err != nil {
		t.Fatalf("start Firestore emulator: %v", err)
	}

	host, err := container.Host(ctx)
	if err != nil {
		t.Fatalf("get Firestore emulator host: %v", err)
	}
	port, err := container.MappedPort(ctx, "8080/tcp")
	if err != nil {
		t.Fatalf("get Firestore emulator port: %v", err)
	}
	t.Setenv("FIRESTORE_EMULATOR_HOST", net.JoinHostPort(host, port.Port()))
}
