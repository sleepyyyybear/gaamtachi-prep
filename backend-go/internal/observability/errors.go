package observability

import (
	"context"
	"errors"
	"net"
	"reflect"
	"runtime/debug"
	"syscall"

	"google.golang.org/grpc/status"
)

const maxErrorTypes = 16

// ErrorAttrs returns diagnostic error metadata without serializing the error message, which may
// contain request content, credentials, or provider response bodies.
func ErrorAttrs(err error) []any {
	if err == nil {
		return nil
	}
	attrs := []any{
		"err_kind", errorKind(err),
		"err_types", errorTypes(err),
		"stack_trace", string(debug.Stack()),
	}
	if grpcStatus, ok := status.FromError(err); ok {
		attrs = append(attrs, "grpc_code", grpcStatus.Code().String())
		var grpcError interface{ GRPCStatus() *status.Status }
		if errors.As(err, &grpcError) {
			if underlyingStatus := grpcError.GRPCStatus(); underlyingStatus != nil {
				attrs = append(attrs, "grpc_message", underlyingStatus.Message())
			}
		}
	}
	var opErr *net.OpError
	if errors.As(err, &opErr) {
		if safeNetworkOperation(opErr.Op) {
			attrs = append(attrs, "network_op", opErr.Op)
		}
		if safeNetworkName(opErr.Net) {
			attrs = append(attrs, "network", opErr.Net)
		}
	}
	var errno syscall.Errno
	if errors.As(err, &errno) {
		attrs = append(attrs, "syscall_errno", uint64(errno))
	}
	return attrs
}

// PanicAttrs reports the recovered value's type and current goroutine stack, never its value.
func PanicAttrs(recovered any) []any {
	panicType := "nil"
	if t := reflect.TypeOf(recovered); t != nil {
		panicType = t.String()
	}
	return []any{"panic_type", panicType, "stack_trace", string(debug.Stack())}
}

func errorKind(err error) string {
	switch {
	case errors.Is(err, context.DeadlineExceeded):
		return "timeout"
	case errors.Is(err, context.Canceled):
		return "canceled"
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		return "timeout"
	}
	return "error"
}

func errorTypes(err error) []string {
	var types []string
	appendErrorTypes(&types, err, 0)
	return types
}

func appendErrorTypes(types *[]string, err error, depth int) {
	if err == nil || depth >= maxErrorTypes || len(*types) >= maxErrorTypes {
		return
	}
	*types = append(*types, reflect.TypeOf(err).String())
	if joined, ok := err.(interface{ Unwrap() []error }); ok {
		for _, cause := range joined.Unwrap() {
			appendErrorTypes(types, cause, depth+1)
		}
		return
	}
	if wrapped, ok := err.(interface{ Unwrap() error }); ok {
		appendErrorTypes(types, wrapped.Unwrap(), depth+1)
	}
}

func safeNetworkOperation(op string) bool {
	switch op {
	case "accept", "dial", "listen", "read", "resolve", "write":
		return true
	default:
		return false
	}
}

func safeNetworkName(network string) bool {
	switch network {
	case "tcp", "tcp4", "tcp6", "udp", "udp4", "udp6", "ip", "ip4", "ip6":
		return true
	default:
		return false
	}
}
