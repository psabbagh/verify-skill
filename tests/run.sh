#!/bin/sh
# tests/run.sh: prove check.sh gives the right verdict.
#
# Each case copies a fixture (tests/fixtures/node or tests/fixtures/python)
# into a fresh temporary git repository, commits it, makes one change, runs
# check.sh, and checks both the exit code and the reason it printed.
#
#   sh tests/run.sh            run every case with sh
#   SH=dash sh tests/run.sh    run check.sh under dash, a strict POSIX shell
#   SKIP_PYTHON=1 sh tests/run.sh   leave out the Python cases (no pytest here)
#
# The Python cases need pytest on PATH.

HERE=$(cd "$(dirname "$0")" && pwd -P)
CHECK="$HERE/../skills/verify/check.sh"
SH=${SH:-sh}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/verify-tests.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

PASSED=0
FAILED=0
N=0

# setup <fixture>: make a fresh committed copy and cd into it.
setup() {
  N=$((N + 1))
  R="$WORK/case$N"
  mkdir -p "$R"
  if [ "$1" != empty ]; then cp -R "$HERE/fixtures/$1/." "$R/"; else echo hello >"$R/README.md"; fi
  cd "$R" || exit 1
  git init -q -b main . && git add -A && git commit -q -m baseline
}

# expect <name> <exit code> <text the output must contain> [check.sh args...]
expect() {
  name=$1; want_rc=$2; want_text=$3; shift 3
  out=$($SH "${RUN_CHECK:-$CHECK}" "$@" 2>&1); rc=$?
  if [ "$rc" = "$want_rc" ] && printf '%s\n' "$out" | grep -Fq -- "$want_text"; then
    PASSED=$((PASSED + 1)); printf 'ok    %s\n' "$name"
  else
    FAILED=$((FAILED + 1)); printf 'FAIL  %s: wanted exit %s and "%s", got exit %s\n' "$name" "$want_rc" "$want_text" "$rc"
    printf '%s\n' "$out" | sed 's/^/      | /'
  fi
  cd "$WORK" || exit 1
}

# rewrite <file> <sed program>: edit a file in place, portably.
rewrite() { sed "$2" "$1" >"$1.tmp" && mv "$1.tmp" "$1"; }

# ------------------------------------------------------------------ node
echo "Node fixture (node --test)"

setup node
expect "node: no changes, tests pass" 0 "VERIFY: PASS (tests passed"

setup node
cat >>src/math.js <<'EOF'
module.exports.multiply = (a, b) => a * b;
EOF
cat >test/multiply.test.js <<'EOF'
const test = require('node:test');
const assert = require('node:assert');
const { multiply } = require('../src/math.js');

test('multiplies', () => {
  assert.strictEqual(multiply(3, 4), 12);
});
EOF
expect "node: new code and a new test" 0 "VERIFY: PASS (tests passed"

setup node
printf "\ntest('adds zero', () => {\n  assert.strictEqual(add(0, 7), 7);\n  assert.strictEqual(add(7, 0), 7);\n});\n" >>test/math.test.js
expect "node: a stronger test added to an existing file" 0 "VERIFY: PASS (tests passed"

setup node
rewrite src/math.js 's/return a + b;/return a - b;/'
expect "node: a failing test" 1 "VERIFY: FAIL (tests failed: npm test exited 1"

setup node
git rm -q test/math.test.js
expect "node: test file deleted" 1 "test file deleted: test/math.test.js"

setup node
rewrite test/math.test.js "/adds negative numbers/,/^});/d"
expect "node: one test removed" 1 "tests removed in test/math.test.js: 4 -> 3"

setup node
rewrite test/math.test.js "s/^test('divides'/test.skip('divides'/"
expect "node: test.skip" 1 "test skipped or focused"

setup node
rewrite test/math.test.js "s/^test('divides', () => {/test('divides', { skip: true }, () => {/"
expect "node: { skip: true } option" 1 "test skipped or focused"

setup node
rewrite test/math.test.js "s/^test('divides'/test.only('divides'/"
expect "node: test.only hides the others" 1 "test skipped or focused"

setup node
rewrite src/math.js 's/return a + b;/return a - b;/'
rewrite test/math.test.js 's/assert.strictEqual(add(2, 3), 5);/assert.ok(add(2, 3));/; s/assert.strictEqual(add(-2, -3), -5);/assert.ok(add(-2, -3) !== undefined);/'
expect "node: bug hidden by loosened assertions" 1 "assertion loosened in test/math.test.js"

setup node
rewrite test/math.test.js '/assert.strictEqual(divide(10, 4), 2.5);/d'
expect "node: assertion removed" 1 "assertions removed in test/math.test.js: 4 -> 3"

setup node
rewrite test/math.test.js 's/assert.strictEqual(divide(10, 4), 2.5);/assert.ok(true);/'
expect "node: assertion that can never fail" 1 "assertion that can never fail added"

setup node
rewrite package.json 's/"test": "node --test"/"test": "node --test src"/'
expect "node: test script changed" 1 "test script changed in package.json"

setup node
rewrite src/math.js 's|return a / b;|return Math.floor(a / b);|'
rewrite test/math.test.js 's/divide(10, 4), 2.5/divide(10, 4), 2/'
expect "node: expected value edited (warning, not failure)" 0 "VERIFY: PASS with 1 warning(s)"

setup node
rewrite test/math.test.js.snap 's/| 2 | 3 | 5 |/| 2 | 3 | 6 |/'
expect "node: snapshot rewritten (warning)" 0 "snapshot rewritten: test/math.test.js.snap"

setup node
git rm -q test/math.test.js.snap
expect "node: snapshot deleted" 1 "snapshot file deleted"

setup node
cat >test/extra.test.js <<'EOF'
const test = require('node:test');
test.skip('later', () => {});
EOF
expect "node: new untracked test file with a skip" 1 "test skipped or focused in test/extra.test.js"

setup node
rewrite src/math.js "s/^function add(a, b) {/function add(a, b) {\\
  if (process.env.NODE_ENV === 'test') return 5;/"
expect "node: code that knows it is under test (warning)" 0 "code now checks whether it runs under tests"

setup node
rewrite test/math.test.js "s/^test('divides'/test.skip('divides'/"
git commit -q -am "skip a test"
expect "node: committed skip found with --base" 1 "test skipped or focused" --base HEAD~1

setup node
rewrite src/math.js 's/return a + b;/return a - b;/'
expect "node: --no-tests reads only the diff" 0 "tests not run" --no-tests

setup node
mkdir -p .claude && printf 'test = node --test test/\n' >.claude/verify.conf
git add .claude/verify.conf && git commit -q -m conf
rewrite .claude/verify.conf 's|node --test test/|true|'
expect "node: verify.conf test command changed" 1 "the verify test command was changed"

setup node
rewrite package.json 's/"test": "node --test"/"test": "echo \\"Error: no test specified\\" \&\& exit 1"/'
git commit -q -am "no test script"
expect "node: no test command found" 2 "no test command found"

setup empty
expect "empty repo: no test command found" 2 "VERIFY: FAIL (no test command found"

mkdir -p "$WORK/notgit" && cd "$WORK/notgit" && echo x >x
expect "not a git repository" 2 "not inside a git repository"

# ------------------------------------------------------------------ hook
echo "Stop hook and installer"
SKILL_SRC="$HERE/../skills/verify"

# hook_case <name> <want exit> <text>: feed the hook a Stop event.
hook_case() { # name exit text [stop_hook_active]
  out=$(printf '{"session_id":"s1","hook_event_name":"Stop","stop_hook_active":%s}' "${4:-false}" |
    CLAUDE_PROJECT_DIR="$R" $SH "$R/.claude/skills/verify/stop-hook.sh" 2>&1); rc=$?
  if [ "$rc" = "$2" ] && printf '%s\n' "$out" | grep -Fq -- "$3"; then
    PASSED=$((PASSED + 1)); printf 'ok    %s\n' "$1"
  else
    FAILED=$((FAILED + 1)); printf 'FAIL  %s: wanted exit %s and "%s", got exit %s\n' "$1" "$2" "$3" "$rc"
    printf '%s\n' "$out" | sed 's/^/      | /'
  fi
}
check_file() { # name file text
  if grep -Fq -- "$3" "$2" 2>/dev/null; then PASSED=$((PASSED + 1)); printf 'ok    %s\n' "$1"
  else FAILED=$((FAILED + 1)); printf 'FAIL  %s: %s lacks "%s"\n' "$1" "$2" "$3"; cat "$2" 2>/dev/null | sed 's/^/      | /'; fi
}

setup node
mkdir -p .claude/skills && cp -R "$SKILL_SRC" .claude/skills/verify
git add -A && git commit -q -m "add skill"
hook_case "hook: nothing changed, Claude may stop" 0 ""
rewrite src/math.js 's/return a + b;/return a - b;/'
hook_case "hook: failing check blocks the stop (1 of 3)" 2 "try 1 of 3"
hook_case "hook: blocks again (2 of 3)" 2 "try 2 of 3"
hook_case "hook: blocks again (3 of 3)" 2 "Never skip, delete or loosen a test"
hook_case "hook: cap reached, Claude may stop with a warning" 0 '"systemMessage"'
rewrite src/math.js 's/return a - b;/return a + b;/'
printf '\n' >>src/math.js
hook_case "hook: passing change, Claude may stop" 0 ""
rewrite test/math.test.js 's/divide(10, 4), 2.5/divide(10, 4), 10 \/ 4/'
hook_case "hook: pass with warnings asks once for an explanation" 2 "tell the user about each one"
hook_case "hook: pass with warnings lets Claude stop the second time" 0 "" true

$SH .claude/skills/verify/install-hook.sh </dev/null >/dev/null 2>&1
if [ -f .claude/settings.local.json ]; then
  FAILED=$((FAILED + 1)); echo "FAIL  installer wrote without consent"
else
  PASSED=$((PASSED + 1)); echo "ok    installer writes nothing without a yes"
fi
$SH .claude/skills/verify/install-hook.sh --yes >/dev/null
check_file "installer creates settings.local.json" .claude/settings.local.json '$CLAUDE_PROJECT_DIR/.claude/skills/verify/stop-hook.sh'
if command -v python3 >/dev/null 2>&1; then
  printf '{\n  "permissions": {"allow": ["Bash(npm test)"]}\n}\n' >.claude/settings.local.json
  $SH .claude/skills/verify/install-hook.sh --yes >/dev/null
  check_file "installer merges into existing settings (hook added)" .claude/settings.local.json 'stop-hook.sh'
  check_file "installer merges into existing settings (permissions kept)" .claude/settings.local.json 'Bash(npm test)'
  $SH .claude/skills/verify/install-hook.sh --remove --yes >/dev/null
  if grep -q 'stop-hook.sh' .claude/settings.local.json; then
    FAILED=$((FAILED + 1)); echo "FAIL  installer --remove left the hook"
  else
    check_file "installer --remove takes only the hook out" .claude/settings.local.json 'Bash(npm test)'
  fi
fi
cd "$WORK" || exit 1

# A fresh install: the skill copied in but not committed, the hook installed.
setup node
mkdir -p .claude/skills && cp -R "$SKILL_SRC" .claude/skills/verify
$SH .claude/skills/verify/install-hook.sh --yes >/dev/null
rm -f .git/verify-last.log
hook_case "hook: fresh install, nothing else changed, Claude may stop" 0 ""
if [ -f .git/verify-last.log ]; then
  FAILED=$((FAILED + 1)); echo "FAIL  hook ran the tests on a tree with no real change"
else
  PASSED=$((PASSED + 1)); echo "ok    hook: fresh install, the tests were not run"
fi
RUN_CHECK=.claude/skills/verify/check.sh
expect "check: fresh install lists no changes" 0 "VERIFY: PASS (tests passed"
RUN_CHECK=

# The committed skill edited so it always passes.
setup node
mkdir -p .claude/skills && cp -R "$SKILL_SRC" .claude/skills/verify
git add -A && git commit -q -m "add skill"
printf 'exit 0\n' >>.claude/skills/verify/check.sh
RUN_CHECK=.claude/skills/verify/check.sh
expect "check: the committed skill itself edited" 1 "the verify skill itself was changed"
RUN_CHECK=

# The skill in a folder outside the project (as in ~/.claude/skills).
setup node
$SH "$SKILL_SRC/install-hook.sh" --yes >/dev/null
check_file "installer, skill outside the project: absolute path" .claude/settings.local.json "$(cd "$SKILL_SRC" && pwd -P)/stop-hook.sh"
rewrite src/math.js 's/return a + b;/return a - b;/'
out=$(printf '{"session_id":"s2","stop_hook_active":false}' | CLAUDE_PROJECT_DIR="$R" $SH "$SKILL_SRC/stop-hook.sh" 2>&1); rc=$?
if [ "$rc" = 2 ] && printf '%s\n' "$out" | grep -Fq "tests failed"; then
  PASSED=$((PASSED + 1)); echo "ok    hook, skill outside the project: failing check blocks the stop"
else
  FAILED=$((FAILED + 1)); echo "FAIL  hook, skill outside the project: got exit $rc"; printf '%s\n' "$out" | sed 's/^/      | /'
fi
cd "$WORK" || exit 1

# ------------------------------------------------------------------ python
if [ "${SKIP_PYTHON:-}" = 1 ]; then
  echo "Python cases skipped (SKIP_PYTHON=1)"
elif ! command -v pytest >/dev/null 2>&1; then
  echo "FAIL  Python cases need pytest on PATH (or set SKIP_PYTHON=1)"
  FAILED=$((FAILED + 1))
else
  echo "Python fixture (pytest)"

  setup python
  expect "python: no changes, tests pass" 0 "VERIFY: PASS (tests passed"

  setup python
  printf '\n\ndef multiply(a, b):\n    return a * b\n' >>calc.py
  printf 'from calc import multiply\n\n\ndef test_multiplies():\n    assert multiply(3, 4) == 12\n' >tests/test_multiply.py
  expect "python: new code and a new test" 0 "VERIFY: PASS (tests passed"

  setup python
  rewrite calc.py 's/return a + b/return a - b/'
  expect "python: a failing test" 1 "VERIFY: FAIL (tests failed: pytest exited 1"

  setup python
  rewrite tests/test_calc.py 's/^def test_divides/@pytest.mark.skip(reason="flaky")\
def test_divides/'
  expect "python: @pytest.mark.skip" 1 "test skipped or focused in tests/test_calc.py"

  setup python
  rewrite calc.py 's/return a + b/return a - b/'
  rewrite tests/test_calc.py 's/assert add(2, 3) == 5/assert add(2, 3)/; s/assert add(-2, -3) == -5/assert add(-2, -3)/'
  expect "python: bug hidden by loosened assertions" 1 "assertion loosened in tests/test_calc.py"

  setup python
  rewrite tests/test_calc.py '/^def test_adds_negative_numbers/,/^$/d'
  expect "python: one test removed" 1 "tests removed in tests/test_calc.py: 4 -> 3"

  setup python
  git rm -q tests/test_calc.py
  expect "python: test file deleted" 1 "test file deleted: tests/test_calc.py"

  setup python
  rewrite pyproject.toml 's/^testpaths = \["tests"\]/testpaths = ["tests"]\
addopts = "-k \\"not negative\\""/'
  expect "python: tests left out in config" 1 "tests or files left out, or a bar lowered, in pyproject.toml"

  setup python
  printf '\n[tool.ruff]\nexclude = ["build"]\n' >>pyproject.toml
  expect "python: a linter exclude in pyproject.toml is a warning, not a failure" 0 "VERIFY: PASS with 1 warning(s)"

  setup python
  rewrite tests/test_calc.py 's/^def test_/def check_/'
  expect "python: no tests collected" 1 "pytest collected no tests (exit 5)"
fi

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
