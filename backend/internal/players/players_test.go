package players_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"game/backend/internal/httpapi"
	"game/backend/internal/players"
	"game/backend/internal/store"
	"game/backend/internal/testdb"
	"game/backend/items"
)

type playerBody struct {
	Items map[string]int64 `json:"items"`
}

func newHandler(t *testing.T) (*store.Store, http.Handler) {
	t.Helper()
	sqlDB := testdb.New(t)
	st := store.New(sqlDB)
	if err := st.SyncItems(context.Background(), []items.Item{
		{ID: "gold", Name: "Gold"},
		{ID: "potion", Name: "Potion"},
	}); err != nil {
		t.Fatalf("sync items: %v", err)
	}
	return st, httpapi.New(sqlDB, players.New(st)).Handler()
}

func getPlayer(t *testing.T, h http.Handler, accountID string) (int, playerBody) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/players/"+accountID, nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out playerBody
	if rec.Code == http.StatusOK {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode response %q: %v", rec.Body.String(), err)
		}
	}
	return rec.Code, out
}

func TestUnknownPlayerReturnsEmptyInventory(t *testing.T) {
	_, h := newHandler(t)
	code, body := getPlayer(t, h, "anon-new")
	if code != http.StatusOK {
		t.Fatalf("status = %d, want 200", code)
	}
	if body.Items == nil || len(body.Items) != 0 {
		t.Fatalf("items = %#v, want empty map", body.Items)
	}
}

func TestKnownPlayerReturnsInventory(t *testing.T) {
	st, h := newHandler(t)
	start := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	_, err := st.RecordRun(context.Background(), store.Run{
		ID:        "0192f6a8-0000-7000-8000-000000000020",
		Outcome:   "won",
		StartedAt: start,
		EndedAt:   start.Add(time.Minute),
		Earners: []store.Earner{
			{AccountID: "anon-alice", Items: map[string]int64{"gold": 4, "potion": 2}},
		},
	})
	if err != nil {
		t.Fatalf("RecordRun: %v", err)
	}

	code, body := getPlayer(t, h, "anon-alice")
	if code != http.StatusOK {
		t.Fatalf("status = %d, want 200", code)
	}
	if len(body.Items) != 2 || body.Items["gold"] != 4 || body.Items["potion"] != 2 {
		t.Fatalf("items = %v, want gold=4 potion=2", body.Items)
	}
}
