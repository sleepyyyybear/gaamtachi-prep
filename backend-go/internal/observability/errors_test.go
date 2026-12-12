package observability

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"strings"
	"syscall"
	"testing"
)

func TestErrorAttrsAreUsefulWithoutLoggingErrorText(t *testing.T) {
	const privateText = "private question and credential"
	err := fmt.Errorf("upstream rejected %s: %w", privateText, &net.OpError{
		Op: "dial", Net: "tcp", Err: syscall.ECONNREFUSED,
	})
	attrs := ErrorAttrs(err)

	var logs bytes.Buffer
	slog.New(slog.NewTextHandler(&logs, nil)).Error("operation failed", attrs...)
	output := logs.String()
	if strings.Contains(output, privateText) {
		t.Fatalf("error text leaked into diagnostics: %s", output)
	}
	for _, want := range []string{
		"err_kind=error", "err_types=", "stack_trace=", "TestErrorAttrsAreUsefulWithoutLoggingErrorText",
		"network_op=dial", "network=tcp", "syscall_errno=",
	} {
		if !strings.Contains(output, want) {
			t.Errorf("diagnostic output lacks %q: %s", want, output)
		}
	}
}

func TestPanicAttrsOmitRecoveredValueAndIncludeStack(t *testing.T) {
	const privateText = "private panic payload"
	var logs bytes.Buffer
	slog.New(slog.NewTextHandler(&logs, nil)).Error("panic recovered", PanicAttrs(privateText)...)
	output := logs.String()
	if strings.Contains(output, privateText) {
		t.Fatalf("panic payload leaked into diagnostics: %s", output)
	}
	for _, want := range []string{"panic_type=string", "stack_trace=", "TestPanicAttrsOmitRecoveredValueAndIncludeStack"} {
		if !strings.Contains(output, want) {
			t.Errorf("panic diagnostics lack %q: %s", want, output)
		}
	}
}

func TestErrorAttrsClassifiesCancellation(t *testing.T) {
	attrs := ErrorAttrs(errors.Join(errors.New("not relevant"), context.Canceled))
	if attrs[0] != "err_kind" || attrs[1] != "canceled" {
		t.Fatalf("unexpected cancellation attributes: %#v", attrs)
	}
}
