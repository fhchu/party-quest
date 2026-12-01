// Package players serves player inventory reads for the relay gateway.
package players

import (
	"net/http"

	"game/backend/internal/httpjson"
	"game/backend/internal/store"
)

// API serves player reads.
type API struct {
	store *store.Store
}

// New returns an API that reads player inventories from s.
func New(s *store.Store) *API {
	return &API{store: s}
}

// Register adds GET /players/{account_id}.
func (a *API) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /players/{account_id}", a.get)
}

type response struct {
	Items map[string]int64 `json:"items"`
}

func (a *API) get(w http.ResponseWriter, r *http.Request) {
	accountID := r.PathValue("account_id")
	if accountID == "" {
		httpjson.Error(w, http.StatusBadRequest, "account_id is required")
		return
	}
	its, err := a.store.InventoryOf(r.Context(), accountID)
	if err != nil {
		httpjson.InternalError(w, r, err)
		return
	}
	httpjson.Write(w, http.StatusOK, response{Items: its})
}
