//go:build integration

package testkit

import (
	"context"
	"testing"
	"time"

	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/modules/mysql"
	"github.com/testcontainers/testcontainers-go/wait"
)

func StartMySQL(t *testing.T) string {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()

	container, err := mysql.Run(ctx, "mysql:8.4",
		mysql.WithDatabase("advisor_test"),
		mysql.WithUsername("advisor_test"),
		mysql.WithPassword("test-password"),
		testcontainers.WithWaitStrategy(
			wait.ForLog("port: 3306  MySQL Community Server").WithStartupTimeout(2*time.Minute),
		),
	)
	if container != nil {
		t.Cleanup(func() {
			terminateCtx, terminateCancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer terminateCancel()
			if err := container.Terminate(terminateCtx); err != nil {
				t.Errorf("terminate MySQL container: %v", err)
			}
		})
	}
	if err != nil {
		t.Fatalf("start MySQL container: %v", err)
	}

	dsn, err := container.ConnectionString(ctx, "parseTime=true", "loc=UTC")
	if err != nil {
		t.Fatalf("get MySQL connection string: %v", err)
	}
	return dsn
}
