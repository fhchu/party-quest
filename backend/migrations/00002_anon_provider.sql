-- +goose Up

-- Switch player_login.provider from 'firebase' to 'anon' for first-party
-- anonymous accounts.
DROP TABLE player_login;

CREATE TABLE player_login (
    provider    TEXT NOT NULL CHECK (provider IN ('anon')),
    subject     TEXT NOT NULL,
    player_id   TEXT NOT NULL REFERENCES player (id),
    created_at  TEXT NOT NULL,
    PRIMARY KEY (provider, subject)
) STRICT;

CREATE INDEX player_login_player_idx ON player_login (player_id);

-- +goose Down

DROP TABLE player_login;

CREATE TABLE player_login (
    provider    TEXT NOT NULL CHECK (provider IN ('firebase')),
    subject     TEXT NOT NULL,
    player_id   TEXT NOT NULL REFERENCES player (id),
    created_at  TEXT NOT NULL,
    PRIMARY KEY (provider, subject)
) STRICT;

CREATE INDEX player_login_player_idx ON player_login (player_id);
