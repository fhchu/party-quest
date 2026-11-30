# Notes for coding agents

`game/` is the Godot 4 client and game server, `relay/` a Go relay,
`backend/` the Go backend.

Always:

- Design calls (UI, game design, code and system architecture) are the
  owner's. Follow `.agents/rules/calls.md` for when and how to ask.
- Build what was asked and nothing beside it. "How do I X?" asks for the
  steps, not for X done.
- If a change seems to want a fallback, a compatibility path or behavior
  nobody mentioned, stop and ask first.
- Before calling something standard or common practice ("most Godot
  projects do X", another game's tick rate), check sources or sample real
  projects. Otherwise say it's an impression and offer to check.
- When you name a file to the owner, link it in your client's clickable
  file-link format so they can open it.
- Work in a worktree, on a branch off `main`. Never commit to or merge
  `main`.
- After changing code (any file but `.md`), `scripts/check.sh` must pass
  before you finish.
- For a new mechanic, data type or piece of shared state, or a change
  that spans more than one of `sim/`, `server/`, `net/` and `client/`
  under `game/`, write a sketch with the `design-sketch` skill and wait
  for the owner's OK before any code. Small changes inside one file skip
  this.
