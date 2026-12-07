#!/bin/sh
# stop-hook.sh: a Claude Code Stop hook. While check.sh fails, it tells Claude
# to keep working instead of stopping, at most VERIFY_STOP_CAP times in a row
# (default 3), then lets it stop and warns you.
#
# Installed by install-hook.sh. Reads the hook's JSON on stdin.
# Exit 0 lets Claude stop; exit 2 sends stderr back to Claude and keeps it going.
# A PASS with warnings keeps Claude going once, to explain them, then lets it stop.

input=$(cat)
HOOK_DIR=$(cd "$(dirname "$0")" && pwd -P)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

# Nothing changed (a question, a read): let Claude stop without running tests.
# Same rule as check.sh: an untracked copy of this skill and your own settings
# file don't count; a change to the committed skill does.
root=$(pwd -P)
skill_ex=':(exclude).claude/settings.local.json'
case $HOOK_DIR in "$root"/*) skill_ex=":(exclude)${HOOK_DIR#"$root"/}" ;; esac
changed=$( {
  git diff --name-only HEAD -- . ':(exclude).claude/settings.local.json'
  git ls-files --others --exclude-standard -- . ':(exclude).claude/settings.local.json' "$skill_ex"
} 2>/dev/null )
if [ -z "$changed" ]; then
  exit 0
fi

session=$(printf '%s' "$input" | tr -d '\n' |
  sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9_-]*\)".*/\1/p')
counter=$(git rev-parse --git-path "verify-stop-${session:-unknown}")
cap=${VERIFY_STOP_CAP:-3}

out=$(sh "$HOOK_DIR/check.sh" 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  rm -f "$counter"
  # Warnings: ask for an explanation once, never twice in a row.
  if printf '%s\n' "$out" | tail -n 1 | grep -q 'warning' &&
     ! printf '%s' "$input" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
    {
      echo "The verify check passed with warnings. Before you stop, tell the user about each one: what changed and why the new version is right."
      printf '%s\n' "$out" | sed -n '/^Findings:/,$p'
    } >&2
    exit 2
  fi
  exit 0
fi

n=$(cat "$counter" 2>/dev/null || echo 0)
n=$((n + 1))
if [ "$n" -gt "$cap" ]; then
  rm -f "$counter"
  verdict=$(printf '%s\n' "$out" | tail -n 1 | sed 's/["\\]/ /g')
  printf '{"systemMessage": "verify: still failing after %s tries, so Claude was allowed to stop. %s"}\n' "$cap" "$verdict"
  exit 0
fi
printf '%s\n' "$n" >"$counter"

{
  echo "The verify check failed (try $n of $cap), so you are not done:"
  printf '%s\n' "$out" | sed -n '/^Findings:/,$p'
  echo
  echo "Fix the cause, then run the check again: sh $HOOK_DIR/check.sh"
  echo "Never skip, delete or loosen a test to make it pass. If a test change is what the user asked for, stop and tell them which finding it explains."
} >&2
exit 2
