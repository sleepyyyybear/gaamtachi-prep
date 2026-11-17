package httpapi

import (
	"sync"
	"time"
)

// limiter is a per-key sliding-minute counter: at most `perMin` events in any 60 seconds.
// Keys are IP addresses or hashed subjects and live only in memory.
type limiter struct {
	perMin int
	now    func() time.Time
	mu     sync.Mutex
	hits   map[string][]time.Time
	sweep  time.Time
}

func newLimiter(perMin int, now func() time.Time) *limiter {
	return &limiter{perMin: perMin, now: now, hits: map[string][]time.Time{}}
}

func (l *limiter) allow(key string) bool {
	if l.perMin <= 0 {
		return true
	}
	t := l.now()
	cut := t.Add(-time.Minute)
	l.mu.Lock()
	defer l.mu.Unlock()
	if t.Sub(l.sweep) > time.Minute { // drop idle keys so memory stays bounded
		for k, v := range l.hits {
			if len(v) == 0 || v[len(v)-1].Before(cut) {
				delete(l.hits, k)
			}
		}
		l.sweep = t
	}
	h := l.hits[key]
	i := 0
	for i < len(h) && h[i].Before(cut) {
		i++
	}
	h = h[i:]
	if len(h) >= l.perMin {
		l.hits[key] = h
		return false
	}
	l.hits[key] = append(h, t)
	return true
}
