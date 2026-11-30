#!/usr/bin/env bash
# Prints what the reviewer agent (.agents/agents/reviewer.md) reads
# before a first review of a branch, in one call: the commit under review,
# its log and diff against BASE, and the rule files it reviews against, all
# read from WORKTREE.
#
#   review-context.sh WORKTREE BRANCH BASE
set -eu

[ $# -eq 3 ] || {
	echo "Usage: review-context.sh WORKTREE BRANCH BASE" >&2
	exit 1
}
worktree="$1" branch="$2" base="$3"
cd "$worktree"

commit="$(git rev-parse "$branch")"
# AGENTS.md is already loaded into the reviewer's system prompt; tests.md is
# only needed when the diff touches test files.
rules=(.agents/rules/design.md .agents/rules/style.md)
if git diff --name-only "$base...$commit" | grep -qE '^game/tests/|_test\.go$'; then
	rules+=(.agents/rules/tests.md)
fi

echo "== Reviewing $branch at $commit"
echo
echo "== Commits since $base"
git log --oneline "$base..$commit"
echo
echo "== Files changed since $base"
git diff --stat "$base...$commit"
for rule in "${rules[@]}"; do
	echo
	echo "== $rule"
	cat "$rule"
done
echo
echo "== git diff $base...$commit"
git diff "$base...$commit"
