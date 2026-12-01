#!/usr/bin/env bash
# Runs the game server and notes restarts in the same container, so a crash
# raises an alert while a deploy's fresh container doesn't.
set -u

# In the container's own files, which a restart keeps and a deploy's new
# container doesn't.
start_marker=/tmp/game-started
if [[ -e $start_marker ]]; then
	echo "entrypoint: restarted in the same container: the last start exited" >&2
else
	: >"$start_marker"
fi

exec godot --headless --path /app/game res://server/main.tscn
