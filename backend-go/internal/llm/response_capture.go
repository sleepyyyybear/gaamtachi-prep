package llm

import (
	"context"
	"io"
	"net/http"
	"sync"
)

type responseCaptureContextKey struct{}

type capturedProviderResponse struct {
	statusCode int
	body       string
	bytesRead  int
	truncated  bool
}

type responseCapture struct {
	mu         sync.Mutex
	statusCode int
	body       []byte
	bytesRead  int
	truncated  bool
}

func withResponseCapture(ctx context.Context) (context.Context, *responseCapture) {
	capture := &responseCapture{}
	return context.WithValue(ctx, responseCaptureContextKey{}, capture), capture
}

func responseCaptureFromContext(ctx context.Context) *responseCapture {
	capture, _ := ctx.Value(responseCaptureContextKey{}).(*responseCapture)
	return capture
}

func (c *responseCapture) startResponse(statusCode int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.statusCode = statusCode
	c.body = c.body[:0]
	c.bytesRead = 0
	c.truncated = false
}

func (c *responseCapture) record(p []byte) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.bytesRead += len(p)
	remaining := maxLoggedModelOutputBytes - len(c.body)
	if remaining > len(p) {
		remaining = len(p)
	}
	if remaining > 0 {
		c.body = append(c.body, p[:remaining]...)
	}
	if remaining < len(p) {
		c.truncated = true
	}
}

func (c *responseCapture) snapshot() capturedProviderResponse {
	c.mu.Lock()
	defer c.mu.Unlock()
	return capturedProviderResponse{
		statusCode: c.statusCode,
		body:       string(append([]byte(nil), c.body...)),
		bytesRead:  c.bytesRead,
		truncated:  c.truncated,
	}
}

type responseCaptureTransport struct {
	base http.RoundTripper
}

func (t responseCaptureTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	response, err := t.base.RoundTrip(req)
	if err != nil || response == nil {
		return response, err
	}
	if capture := responseCaptureFromContext(req.Context()); capture != nil && response.Body != nil {
		capture.startResponse(response.StatusCode)
		response.Body = &responseCaptureBody{ReadCloser: response.Body, capture: capture}
	}
	return response, nil
}

type responseCaptureBody struct {
	io.ReadCloser
	capture *responseCapture
}

func (b *responseCaptureBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	if n > 0 {
		b.capture.record(p[:n])
	}
	return n, err
}

func newResponseCaptureHTTPClient() *http.Client {
	return &http.Client{Transport: responseCaptureTransport{base: http.DefaultTransport}}
}
