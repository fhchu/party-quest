package store_test

import (
	"context"
	"testing"
	"time"

	"game/backend/internal/store"
	"game/backend/internal/testdb"
	"game/backend/items"
)

func TestInventoryOfUnknownAccountIsEmptyAndCreatesNoPlayer(t *testing.T) {
	sqlDB := testdb.New(t)
	st := store.New(sqlDB)

	got, err := st.InventoryOf(context.Background(), "anon-unknown")
	if err != nil {
		t.Fatalf("InventoryOf: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("items = %v, want empty", got)
	}
	var players int
	if err := sqlDB.QueryRowContext(context.Background(), `SELECT COUNT(*) FROM player`).Scan(&players); err != nil {
		t.Fatalf("count players: %v", err)
	}
	if players != 0 {
		t.Fatalf("players = %d, want 0", players)
	}
}

func TestInventoryOfReturnsStoredItems(t *testing.T) {
	sqlDB := testdb.New(t)
	st := store.New(sqlDB)
	ctx := context.Background()
	if err := st.SyncItems(ctx, []items.Item{
		{ID: "gold", Name: "Gold"},
		{ID: "potion", Name: "Potion"},
	}); err != nil {
		t.Fatalf("sync items: %v", err)
	}
	start := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	_, err := st.RecordRun(ctx, store.Run{
		ID:        "0192f6a8-0000-7000-8000-000000000010",
		Outcome:   "won",
		StartedAt: start,
		EndedAt:   start.Add(time.Minute),
		Earners: []store.Earner{
			{AccountID: "anon-alice", Items: map[string]int64{"gold": 3, "potion": 1}},
			{AccountID: "anon-bob", Items: map[string]int64{"gold": 7}},
		},
	})
	if err != nil {
		t.Fatalf("RecordRun: %v", err)
	}

	got, err := st.InventoryOf(ctx, "anon-alice")
	if err != nil {
		t.Fatalf("InventoryOf: %v", err)
	}
	if len(got) != 2 || got["gold"] != 3 || got["potion"] != 1 {
		t.Fatalf("items = %v, want gold=3 potion=1", got)
	}
}
