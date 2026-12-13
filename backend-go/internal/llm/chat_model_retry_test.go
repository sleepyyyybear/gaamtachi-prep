package llm

import (
	"errors"
	"net/http"
	"testing"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func TestGenerationFailureRetryable(t *testing.T) {
	tests := []struct {
		name   string
		failure generationFailure
		want   bool
	}{
		{
			name:    "gRPC unavailable",
			failure: generationFailure{boundary: "model_call", cause: status.Error(codes.Unavailable, "provider unavailable")},
			want:    true,
		},
		{
			name:    "gRPC resource exhausted",
			failure: generationFailure{boundary: "model_call", cause: status.Error(codes.ResourceExhausted, "provider busy")},
			want:    true,
		},
		{
			name:    "provider HTTP 503",
			failure: generationFailure{boundary: "model_call", providerHTTPStatus: http.StatusServiceUnavailable, cause: errors.New("provider error")},
			want:    true,
		},
		{
			name:    "provider HTTP 429",
			failure: generationFailure{boundary: "model_call", providerHTTPStatus: http.StatusTooManyRequests, cause: errors.New("provider error")},
			want:    true,
		},
		{
			name:    "structured output decode",
			failure: generationFailure{boundary: "structured_output_decode", cause: status.Error(codes.Unavailable, "decode error")},
			want:    false,
		},
		{
			name:    "permanent provider error",
			failure: generationFailure{boundary: "model_call", cause: status.Error(codes.PermissionDenied, "invalid key")},
			want:    false,
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := test.failure.RetryableGeneration(); got != test.want {
				t.Fatalf("RetryableGeneration() = %t, want %t", got, test.want)
			}
		})
	}
}