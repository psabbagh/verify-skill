#!/bin/sh
# install-hook.sh: add the verify Stop hook to this project's
# .claude/settings.local.json (your own settings, not shared with the team).
#
#   sh install-hook.sh            show the change and ask before writing
#   sh install-hook.sh --yes      write without asking
#   sh install-hook.sh --remove   take the hook out again
#
# Run it from inside the project. Merging into a settings file that already
# exists needs python3; without it, the snippet to add by hand is printed.

MODE=install
YES=0
for a in "$@"; do
  case $a in
    --yes|-y) YES=1 ;;
    --remove) MODE=remove ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install-hook.sh: unknown option $a"; exit 2 ;;
  esac
done

SKILL_DIR=$(cd "$(dirname "$0")" && pwd -P)
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Run this inside a git repository (the project to protect)."; exit 2; }
ROOT=$(cd "$ROOT" && pwd -P)
case $SKILL_DIR in
  "$ROOT"/*) CMD="sh \"\$CLAUDE_PROJECT_DIR/${SKILL_DIR#"$ROOT"/}/stop-hook.sh\"" ;;
  *) CMD="sh \"$SKILL_DIR/stop-hook.sh\"" ;;
esac
SETTINGS="$ROOT/.claude/settings.local.json"

json_cmd=$(printf '%s' "$CMD" | sed 's/\\/\\\\/g; s/"/\\"/g')
SNIPPET="{
  \"hooks\": {
    \"Stop\": [
      { \"hooks\": [ { \"type\": \"command\", \"command\": \"$json_cmd\", \"timeout\": 600 } ] }
    ]
  }
}"

if [ "$MODE" = install ] && [ -f "$SETTINGS" ] && grep -q 'stop-hook.sh' "$SETTINGS"; then
  echo "Already installed in $SETTINGS"; exit 0
fi
if [ "$MODE" = remove ] && { [ ! -f "$SETTINGS" ] || ! grep -q 'stop-hook.sh' "$SETTINGS"; }; then
  echo "Not installed in $SETTINGS, nothing to remove."; exit 0
fi

if [ "$MODE" = install ]; then
  echo "This adds a Stop hook to $SETTINGS:"
  echo "  $CMD"
  echo "While check.sh fails, Claude is told to keep working instead of stopping, up to 3 times in a row. On a pass with warnings, it is asked once to explain them."
else
  echo "This removes the verify Stop hook from $SETTINGS."
fi

if [ "$YES" != 1 ]; then
  printf 'Go ahead? [y/N] '
  # Read the answer from the terminal; with no terminal, from standard input.
  if ! answer=$( { read -r a </dev/tty && printf '%s' "$a"; } 2>/dev/null ); then
    read -r answer || answer=''
  fi
  echo
  case $answer in
    y|Y|yes|YES) ;;
    *) echo "Nothing written. Run again with --yes to write without asking."; exit 1 ;;
  esac
fi

mkdir -p "$ROOT/.claude"
if [ "$MODE" = install ] && [ ! -f "$SETTINGS" ]; then
  printf '%s\n' "$SNIPPET" >"$SETTINGS"
  echo "Wrote $SETTINGS. Start a new Claude Code session, or open /hooks, for it to take effect."
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is not here to merge into the existing $SETTINGS."
  if [ "$MODE" = install ]; then echo "Add this to it by hand:"; printf '%s\n' "$SNIPPET"
  else echo "Delete the Stop entry whose command ends in stop-hook.sh by hand."; fi
  exit 1
fi

python3 - "$SETTINGS" "$MODE" "$CMD" <<'PY' || exit 1
import json, sys
path, mode, cmd = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(path) as f:
        data = json.load(f)
except ValueError as e:
    sys.exit("Could not read %s as JSON (%s). Nothing written." % (path, e))
hooks = data.setdefault("hooks", {})
stop = hooks.get("Stop", [])
if mode == "install":
    stop.append({"hooks": [{"type": "command", "command": cmd, "timeout": 600}]})
else:
    kept = []
    for group in stop:
        group["hooks"] = [h for h in group.get("hooks", []) if "stop-hook.sh" not in h.get("command", "")]
        if group["hooks"]:
            kept.append(group)
    stop = kept
if stop:
    hooks["Stop"] = stop
else:
    hooks.pop("Stop", None)
if not hooks:
    data.pop("hooks", None)
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
if [ "$MODE" = install ]; then echo "Added the hook to $SETTINGS. Start a new Claude Code session, or open /hooks, for it to take effect."
else echo "Removed the hook from $SETTINGS."; fi
