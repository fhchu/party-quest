package store

import "context"

// InventoryOf returns every item count stored for accountID under the
// anonymous provider. An unknown account returns an empty map without
// creating a player row.
func (s *Store) InventoryOf(ctx context.Context, accountID string) (map[string]int64, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT i.item_id, i.count
		FROM inventory i
		JOIN player_login l ON l.player_id = i.player_id
		WHERE l.provider = $1 AND l.subject = $2`,
		anonProvider, accountID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := map[string]int64{}
	for rows.Next() {
		var itemID string
		var count int64
		if err := rows.Scan(&itemID, &count); err != nil {
			return nil, err
		}
		out[itemID] = count
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}
