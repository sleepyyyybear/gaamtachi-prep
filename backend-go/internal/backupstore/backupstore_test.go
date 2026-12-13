package backupstore

import (
	"encoding/json"
	"errors"
	"testing"
)

func TestNormalizeEventsCanonicalizesPayloadAndRejectsConflicts(t *testing.T) {
	got, err := NormalizeEvents([]Event{
		{ID: "event-1", Payload: json.RawMessage(`{"type":"doseTaken","id":"event-1","payload":{"b":2,"a":1}}`)},
		{ID: "event-1", Payload: json.RawMessage(`{"payload":{"a":1,"b":2},"id":"event-1","type":"doseTaken"}`)},
	})
	if err != nil {
		t.Fatalf("normalize events: %v", err)
	}
	if string(got[0].Payload) != string(got[1].Payload) {
		t.Fatalf("canonical payloads differ: %s vs %s", got[0].Payload, got[1].Payload)
	}

	_, err = NormalizeEvents([]Event{
		{ID: "event-1", Payload: json.RawMessage(`{"id":"event-1","type":"doseTaken"}`)},
		{ID: "event-1", Payload: json.RawMessage(`{"id":"event-1","type":"doseSkipped"}`)},
	})
	if !errors.Is(err, ErrEventConflict) {
		t.Fatalf("conflicting duplicate error = %v, want ErrEventConflict", err)
	}
}

func TestNormalizeEventsEnforcesLimitsAndEventIdentity(t *testing.T) {
	if _, err := NormalizeEvents(make([]Event, MaxEventsPerBatch+1)); !errors.Is(err, ErrBatchTooLarge) {
		t.Fatalf("oversized batch error = %v, want ErrBatchTooLarge", err)
	}
	if _, err := NormalizePayload("event-1", []byte(`{"id":"other"}`)); !errors.Is(err, ErrInvalidEvent) {
		t.Fatalf("mismatched payload ID error = %v, want ErrInvalidEvent", err)
	}
	if _, err := NormalizePayload("event-1", []byte(`{"id":"event-1"} {}`)); !errors.Is(err, ErrInvalidEvent) {
		t.Fatalf("multiple JSON values error = %v, want ErrInvalidEvent", err)
	}
	oversized := []byte(`{"id":"event-1","payload":"` + string(make([]byte, MaxEventPayloadBytes)) + `"}`)
	if _, err := NormalizePayload("event-1", oversized); !errors.Is(err, ErrEventTooLarge) {
		t.Fatalf("oversized event error = %v, want ErrEventTooLarge", err)
	}
}

func TestFirestorePayloadPreservesIntegerValues(t *testing.T) {
	got, err := FirestorePayload(json.RawMessage(`{"id":"event-1","schemaVersion":1,"payload":{"count":7}}`))
	if err != nil {
		t.Fatalf("convert Firestore payload: %v", err)
	}
	if _, ok := got["schemaVersion"].(int64); !ok {
		t.Fatalf("schemaVersion type = %T, want int64", got["schemaVersion"])
	}
	nested := got["payload"].(map[string]interface{})
	if _, ok := nested["count"].(int64); !ok {
		t.Fatalf("nested count type = %T, want int64", nested["count"])
	}
}
