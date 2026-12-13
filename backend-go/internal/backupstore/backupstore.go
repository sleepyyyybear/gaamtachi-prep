// Package backupstore defines the bounded event contract shared by account-store implementations.
package backupstore

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"strconv"
)

const (
	MaxEventsPerBatch    = 32
	MaxEventPayloadBytes = 256 << 10
	MaxEventIDBytes      = 256
	MaxBackupBodyBytes   = MaxEventsPerBatch*MaxEventPayloadBytes + (16 << 10)
)

var (
	ErrBatchTooLarge    = errors.New("backup event batch exceeds the limit")
	ErrEventTooLarge    = errors.New("backup event exceeds the size limit")
	ErrInvalidEvent     = errors.New("invalid backup event")
	ErrEventConflict    = errors.New("backup event ID has conflicting content")
	ErrInvalidPageLimit = errors.New("invalid backup event page limit")
	ErrCursorOutOfRange = errors.New("backup event cursor is out of range")
	ErrCursorExhausted  = errors.New("backup event cursor is exhausted")
)

type Event struct {
	ID      string
	Payload json.RawMessage
}

type StoredEvent struct {
	ID      string
	Payload json.RawMessage
	Cursor  uint64
}

type PushResult struct {
	Accepted   int
	Duplicates int
}

type Page struct {
	Events     []StoredEvent
	NextCursor uint64
	HasMore    bool
}

func NormalizeEvents(events []Event) ([]Event, error) {
	if len(events) > MaxEventsPerBatch {
		return nil, ErrBatchTooLarge
	}
	normalized := make([]Event, 0, len(events))
	seen := make(map[string]json.RawMessage, len(events))
	for _, event := range events {
		payload, err := NormalizePayload(event.ID, event.Payload)
		if err != nil {
			return nil, err
		}
		if previous, ok := seen[event.ID]; ok && !bytes.Equal(previous, payload) {
			return nil, ErrEventConflict
		}
		seen[event.ID] = payload
		normalized = append(normalized, Event{ID: event.ID, Payload: payload})
	}
	return normalized, nil
}

func NormalizePayload(id string, payload []byte) (json.RawMessage, error) {
	if id == "" || len(id) > MaxEventIDBytes {
		return nil, ErrInvalidEvent
	}
	if len(payload) > MaxEventPayloadBytes {
		return nil, ErrEventTooLarge
	}
	decoder := json.NewDecoder(bytes.NewReader(payload))
	decoder.UseNumber()
	var value interface{}
	if err := decoder.Decode(&value); err != nil {
		return nil, fmt.Errorf("%w: event payload must be a JSON object", ErrInvalidEvent)
	}
	var trailing interface{}
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		return nil, fmt.Errorf("%w: event payload must contain one JSON value", ErrInvalidEvent)
	}
	object, ok := value.(map[string]interface{})
	if !ok {
		return nil, fmt.Errorf("%w: event payload must be a JSON object", ErrInvalidEvent)
	}
	payloadID, ok := object["id"].(string)
	if !ok || payloadID != id {
		return nil, fmt.Errorf("%w: event ID does not match payload", ErrInvalidEvent)
	}
	canonical, err := json.Marshal(object)
	if err != nil {
		return nil, fmt.Errorf("%w: cannot normalize event payload", ErrInvalidEvent)
	}
	if len(canonical) > MaxEventPayloadBytes {
		return nil, ErrEventTooLarge
	}
	return canonical, nil
}

func FirestorePayload(payload json.RawMessage) (map[string]interface{}, error) {
	decoder := json.NewDecoder(bytes.NewReader(payload))
	decoder.UseNumber()
	var value interface{}
	if err := decoder.Decode(&value); err != nil {
		return nil, fmt.Errorf("%w: cannot decode stored event", ErrInvalidEvent)
	}
	object, ok := value.(map[string]interface{})
	if !ok {
		return nil, ErrInvalidEvent
	}
	converted, err := firestoreValue(object)
	if err != nil {
		return nil, err
	}
	return converted.(map[string]interface{}), nil
}

func firestoreValue(value interface{}) (interface{}, error) {
	switch value := value.(type) {
	case json.Number:
		if integer, err := value.Int64(); err == nil {
			return integer, nil
		}
		floating, err := value.Float64()
		if err != nil || math.IsInf(floating, 0) || math.IsNaN(floating) {
			return nil, fmt.Errorf("%w: unsupported JSON number %s", ErrInvalidEvent, strconv.Quote(value.String()))
		}
		return floating, nil
	case map[string]interface{}:
		converted := make(map[string]interface{}, len(value))
		for key, nested := range value {
			result, err := firestoreValue(nested)
			if err != nil {
				return nil, err
			}
			converted[key] = result
		}
		return converted, nil
	case []interface{}:
		converted := make([]interface{}, len(value))
		for i, nested := range value {
			result, err := firestoreValue(nested)
			if err != nil {
				return nil, err
			}
			converted[i] = result
		}
		return converted, nil
	default:
		return value, nil
	}
}
