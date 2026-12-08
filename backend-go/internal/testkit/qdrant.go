//go:build integration

package testkit

import (
	"context"
	"testing"
	"time"

	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/wait"
)

func StartQdrant(t *testing.T) (string, int, int) {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()

	container, err := testcontainers.Run(ctx, "qdrant/qdrant:v1.20.1",
		testcontainers.WithExposedPorts("6333/tcp", "6334/tcp"),
		testcontainers.WithWaitStrategy(
			wait.ForHTTP("/healthz").WithPort("6333/tcp").WithStartupTimeout(2*time.Minute),
		),
	)
	if container != nil {
		t.Cleanup(func() {
			terminateCtx, terminateCancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer terminateCancel()
			if err := container.Terminate(terminateCtx); err != nil {
				t.Errorf("terminate Qdrant container: %v", err)
			}
		})
	}
	if err != nil {
		t.Fatalf("start Qdrant container: %v", err)
	}

	host, err := container.Host(ctx)
	if err != nil {
		t.Fatalf("get Qdrant host: %v", err)
	}
	grpcPort, err := container.MappedPort(ctx, "6334/tcp")
	if err != nil {
		t.Fatalf("get Qdrant gRPC port: %v", err)
	}
	httpPort, err := container.MappedPort(ctx, "6333/tcp")
	if err != nil {
		t.Fatalf("get Qdrant HTTP port: %v", err)
	}
	return host, int(grpcPort.Num()), int(httpPort.Num())
}
