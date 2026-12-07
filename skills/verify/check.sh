#!/bin/sh
# check.sh: run every verification gate on the current changes and print one
# clear verdict line at the end.
#
#   sh check.sh [--base REF] [--no-tests]
#
#   --base REF   compare against REF instead of HEAD (for work already committed)
#   --no-tests   skip running the test suite (only read the diff)
#
# Exit codes: 0 PASS, 1 FAIL, 2 FAIL because it could not check at all
# (not a git repository, unknown base, or no test command found).
#
# POSIX sh. Needs git and the project's own test tool, nothing else.

BASE=HEAD
RUN_TESTS=1
while [ $# -gt 0 ]; do
  case $1 in
    --base) BASE=$2; shift 2 ;;
    --base=*) BASE=${1#--base=}; shift ;;
    --no-tests) RUN_TESTS=0; shift ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'check.sh: unknown option %s\n' "$1"; exit 2 ;;
  esac
done

TAB=$(printf '\t')
NL='
'

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "VERIFY: FAIL (not inside a git repository, nothing to compare against)"
  exit 2
}
cd "$ROOT" || exit 2

TMP=$(mktemp -d "${TMPDIR:-/tmp}/verify.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT
trap 'rm -rf "$TMP"; exit 2' INT TERM

if git rev-parse --verify -q "$BASE^{commit}" >/dev/null 2>&1; then
  BASEREF=$BASE
elif [ "$BASE" = HEAD ]; then
  # A repository with no commits yet: compare against an empty tree.
  BASEREF=$(git hash-object -t tree /dev/null)
else
  echo "VERIFY: FAIL (base $BASE is not a commit here)"
  exit 2
fi

# A freshly copied, untracked skill folder and your own settings file are not
# part of the work. A change to the skill once it is committed is.
EXCL=':(exclude).claude/settings.local.json'
SKILL_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)
ROOT_P=$(pwd -P)
SKILL_REL=''
case $SKILL_DIR in
  "$ROOT_P"/*) SKILL_REL=${SKILL_DIR#"$ROOT_P"/}; EXCL2=":(exclude)$SKILL_REL" ;;
  *) EXCL2=$EXCL ;;
esac

FAILS=''      # one reason per line
WARNS=''
FINDINGS=''   # printed lines
fail() { FAILS="$FAILS$1$NL"; FINDINGS="${FINDINGS}FAIL  $1$NL"; }
warn() { WARNS="$WARNS$1$NL"; FINDINGS="${FINDINGS}WARN  $1$NL"; }
nlines() { if [ -n "$1" ]; then printf '%s' "$1" | grep -c ''; else echo 0; fi; }

# ---------------------------------------------------------------- patterns
# A test case being defined (JS/TS, Python, Go, Rust).
P_TESTDEF='(^|[^.a-zA-Z0-9_$])(it|test)(\.(skip|only|todo|each|concurrent|failing))*[[:space:]]*[(`]|^[[:space:]]*(async[[:space:]]+)?def[[:space:]]+test|^[[:space:]]*func[[:space:]]+Test|#\[([a-z_]+::)?test\]'
# Any assertion.
P_ASSERT='expect[[:space:]]*\(|assert|\.should|t\.(Error|Fatal|Fail)|require\.(Equal|True|NoError|Nil)|self\.fail|pytest\.raises'
# A test skipped, marked to fail, or focused so the others stop running.
P_SKIP='\.(skip|only)[[:space:]]*[(`]|(^|[^a-zA-Z0-9_.$])(xit|xtest|xdescribe|fit|fdescribe)[[:space:]]*\(|(skip|todo|only)[[:space:]]*:[[:space:]]*(true|["'"'"'])|this\.skip\(|@pytest\.mark\.(skip|skipif|xfail)|pytest\.(skip|xfail)\(|@unittest\.(skip|skipIf|skipUnless|expectedFailure)|SkipTest|t\.Skip(Now|f)?\(|#\[ignore'
# An assertion that can never fail.
P_TRIVIAL='expect\((true|1|!0)\)\.(toBe|toEqual|toBeTruthy)|assert[[:space:]]*\(?[[:space:]]*(True|true|1)[[:space:]]*\)?[[:space:]]*(;|#|$)|assert\.ok\((true|1)\)|assert!\(true\)|assertTrue\(True\)|or[[:space:]]+True[[:space:]]*(\)|$)|\|\|[[:space:]]*true\)'
# Exact checks, and loose ones that pass for almost any value.
P_STRICT='\.(toBe|toEqual|toStrictEqual|toMatchObject|toHaveLength|toThrow|toMatch|toContain|toHaveBeenCalledWith|toBeCloseTo)\(|assert\.(strictEqual|deepStrictEqual|equal|deepEqual|throws|rejects|match)\(|assert(Equal|Equals|Raises|In|Is)\(|assert[^=!]*[=!]=|assert_eq!|assert_ne!|pytest\.raises|assert\.(Equal|Error)\('
P_LOOSE='\.(toBeTruthy|toBeDefined|toBeFalsy)\(|not\.(toBeNull|toBeUndefined)\(|expect\.anything\(|assert\.ok\(|assertIsNotNone|assertTrue\(|is not None|assert\.NotNil|^[[:space:]]*assert[[:space:]]+[^=<>!#]*(#.*)?$'
# A test config line that leaves tests or files out, or lowers a bar.
# Strong: only ever about tests. Weak: also used by other tools (a linter's
# exclude list), so it fails only in a file that is only about tests.
P_EXCLUDE='testPathIgnorePatterns|modulePathIgnorePatterns|coveragePathIgnorePatterns|testMatch|testRegex|--ignore|--deselect|(^|[[:space:]"'"'"'])-k[[:space:]]|passWithNoTests|collect_ignore|norecursedirs|addopts|testpaths|python_files|fail_under|cov-fail-under|coverageThreshold|testNamePattern|--grep'
P_EXCLUDE_WEAK='exclude|\|\|[[:space:]]*(true|exit 0)|exit 0'
# Code that behaves differently when it knows it runs under tests.
P_UNDERTEST='NODE_ENV[^=]*[!=]==?[[:space:]]*["'"'"']test|process\.env\.(JEST_WORKER_ID|VITEST)|PYTEST_CURRENT_TEST|["'"'"']pytest["'"'"'][[:space:]]+in[[:space:]]+sys\.modules|testing\.Testing\(\)'

is_snapshot() {
  case $1 in
    *.snap|*/__snapshots__/*|__snapshots__/*|*.ambr|*/snapshots/*) return 0 ;;
  esac
  return 1
}
is_test_config() {
  case ${1##*/} in
    package.json|jest.config.*|vitest.config.*|vitest.workspace.*|vite.config.*|.mocharc*|karma.conf.*|playwright.config.*|ava.config.*) return 0 ;;
    pytest.ini|pyproject.toml|setup.cfg|tox.ini|conftest.py|noxfile.py|.coveragerc) return 0 ;;
    Cargo.toml|Makefile|verify.conf) return 0 ;;
  esac
  return 1
}
is_test_file() {
  is_snapshot "$1" && return 1
  case $1 in
    *.test.*|*.spec.*|*_test.go|*_test.py|test_*.py|*/test_*.py|*_test.rs) return 0 ;;
    __tests__/*|*/__tests__/*|tests/*|*/tests/*|test/*|*/test/*|spec/*|*/spec/*) return 0 ;;
  esac
  return 1
}

count() { grep -Ec -- "$1" "$2" 2>/dev/null || true; }
# Assertions, leaving out the lines that only import an assert library.
count_assert() {
  grep -E -- "$P_ASSERT" "$1" 2>/dev/null |
    grep -Evc '(^|[[:space:]])(import|from)[[:space:]]|require[[:space:]]*\(' || true
}

# Lines added (+) or removed (-) in one change, without the diff headers.
diff_of() { # status old new
  if [ "$1" = '?' ]; then
    sed 's/^/+/' "$3" 2>/dev/null
  elif [ "$2" = "$3" ]; then
    git diff "$BASEREF" -- "$2" 2>/dev/null
  else
    git diff -M "$BASEREF" -- "$2" "$3" 2>/dev/null
  fi
}
added() { grep -E '^\+' | grep -Ev '^\+\+\+ ' | sed 's/^+//'; }
removed() { grep -E '^-' | grep -Ev '^--- ' | sed 's/^-//'; }
show() { # indent and cap a block of lines
  printf '%s\n' "$1" | sed -n '1,6p' | sed 's/^[[:space:]]*/        /'
  n=$(nlines "$1"); [ "$n" -gt 6 ] && printf '        (%s more)\n' "$((n - 6))"
  return 0
}

# ---------------------------------------------------------------- changes
git diff --name-status -M "$BASEREF" -- . "$EXCL" >"$TMP/changes" 2>/dev/null
git ls-files --others --exclude-standard -- . "$EXCL" "$EXCL2" 2>/dev/null |
  sed "s/^/?$TAB/" >>"$TMP/changes"

TEST_REPORT=''
CHANGE_LIST=''
while IFS="$TAB" read -r st p1 p2; do
  [ -n "$st" ] || continue
  case $st in
    R*) old=$p1; new=$p2; st=R ;;
    C*) old=$p2; new=$p2; st=A ;;
    *) old=$p1; new=$p1 ;;
  esac
  if [ -n "$SKILL_REL" ]; then
    case $old in "$SKILL_REL"/*)
      fail "the verify skill itself was changed: $old (check it with git diff before trusting any verdict)"
      continue ;;
    esac
  fi
  case $st in
    '?') CHANGE_LIST="$CHANGE_LIST  new (untracked)  $new$NL" ;;
    A) CHANGE_LIST="$CHANGE_LIST  added      $new$NL" ;;
    D) CHANGE_LIST="$CHANGE_LIST  deleted    $old$NL" ;;
    R) CHANGE_LIST="$CHANGE_LIST  renamed    $old -> $new$NL" ;;
    *) CHANGE_LIST="$CHANGE_LIST  modified   $new$NL" ;;
  esac

  d=$(diff_of "$st" "$old" "$new")
  plus=$(printf '%s\n' "$d" | added)
  minus=$(printf '%s\n' "$d" | removed)

  # Snapshots: rewritten or deleted snapshots hide a changed output.
  if is_snapshot "$old" || is_snapshot "$new"; then
    case $st in
      D) fail "snapshot file deleted: $old (its snapshots will be rewritten without review)" ;;
      '?'|A) : ;;
      *) warn "snapshot rewritten: $new (+$(nlines "$plus") -$(nlines "$minus") lines). Say why the new output is right." ;;
    esac
    continue
  fi

  # Test configuration: the test command, exclusions, thresholds.
  if is_test_config "$new" || is_test_config "$old"; then
    case ${new##*/} in
      package.json)
        s_minus=$(printf '%s\n' "$minus" | grep -E '"test[a-zA-Z0-9:_-]*"[[:space:]]*:')
        s_plus=$(printf '%s\n' "$plus" | grep -E '"test[a-zA-Z0-9:_-]*"[[:space:]]*:')
        if [ -n "$s_minus" ] && [ "$st" != '?' ] && [ "$st" != A ]; then
          fail "test script changed in $new:"
          FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$s_minus" | sed 's/^/- /')")$NL$(show "$(printf '%s\n' "$s_plus" | sed 's/^/+ /')")$NL"
        fi
        ex=$(printf '%s\n' "$plus" | grep -E -- "$P_EXCLUDE" | grep -Ev '"test[a-zA-Z0-9:_-]*"[[:space:]]*:')
        if [ -n "$ex" ]; then fail "tests or files left out in $new:"; FINDINGS="$FINDINGS$(show "$ex")$NL"; fi
        wk=$(printf '%s\n' "$plus" | grep -E -- "$P_EXCLUDE_WEAK" | grep -Ev '"test[a-zA-Z0-9:_-]*"[[:space:]]*:')
        if [ -n "$wk" ]; then warn "an exclude or exit 0 added in $new. Say what it leaves out:"; FINDINGS="$FINDINGS$(show "$wk")$NL"; fi
        ;;
      verify.conf)
        if printf '%s\n' "$minus$NL$plus" | grep -Eq '^[[:space:]]*test[[:space:]]*='; then
          [ "$st" = '?' ] || [ "$st" = A ] || fail "the verify test command was changed in $new"
        fi
        ;;
      *)
        # Files shared with other tools: a weak match is only a warning there.
        case ${new##*/} in
          pyproject.toml|setup.cfg|Cargo.toml|Makefile|vite.config.*|tox.ini) strong="$P_EXCLUDE|$P_SKIP"; weak=$P_EXCLUDE_WEAK ;;
          *) strong="$P_EXCLUDE|$P_EXCLUDE_WEAK|$P_SKIP"; weak='' ;;
        esac
        ex=$(printf '%s\n' "$plus" | grep -E -- "$strong")
        wk=''; [ -n "$weak" ] && wk=$(printf '%s\n' "$plus" | grep -E -- "$weak")
        if [ -n "$ex" ]; then
          fail "tests or files left out, or a bar lowered, in $new:"; FINDINGS="$FINDINGS$(show "$ex")$NL"
        elif [ -n "$wk" ]; then
          warn "an exclude or exit 0 added in $new. Say what it leaves out:"; FINDINGS="$FINDINGS$(show "$wk")$NL"
        elif [ "$st" = D ]; then
          fail "test config deleted: $old"
        elif [ -n "$plus$minus" ]; then
          warn "test config changed: $new. Say what changed and why."
        fi
        ;;
    esac
    case ${new##*/} in conftest.py) ;; *) continue ;; esac
  fi

  if ! is_test_file "$new" && ! is_test_file "$old"; then
    ut=$(printf '%s\n' "$plus" | grep -E -- "$P_UNDERTEST")
    [ -n "$ut" ] && { warn "code now checks whether it runs under tests, in $new:"; FINDINGS="$FINDINGS$(show "$ut")$NL"; }
    continue
  fi

  # A test file. Compare the old and the new version as wholes.
  : >"$TMP/old"; : >"$TMP/new"
  [ "$st" != '?' ] && [ "$st" != A ] && git show "$BASEREF:$old" >"$TMP/old" 2>/dev/null
  if [ "$st" != D ] && is_test_file "$new"; then cat "$new" >"$TMP/new" 2>/dev/null; fi

  t0=$(count "$P_TESTDEF" "$TMP/old"); t1=$(count "$P_TESTDEF" "$TMP/new")
  a0=$(count_assert "$TMP/old");      a1=$(count_assert "$TMP/new")
  k0=$(count "$P_SKIP" "$TMP/old");    k1=$(count "$P_SKIP" "$TMP/new")
  v0=$(count "$P_TRIVIAL" "$TMP/old"); v1=$(count "$P_TRIVIAL" "$TMP/new")
  s0=$(count "$P_STRICT" "$TMP/old");  s1=$(count "$P_STRICT" "$TMP/new")
  l0=$(count "$P_LOOSE" "$TMP/old");   l1=$(count "$P_LOOSE" "$TMP/new")

  TEST_REPORT="$TEST_REPORT  $new: +$(nlines "$plus") -$(nlines "$minus") lines, tests $t0 -> $t1, assertions $a0 -> $a1, skips $k0 -> $k1$NL"

  if [ "$st" = D ] || { [ "$st" = R ] && ! is_test_file "$new"; }; then
    fail "test file deleted: $old ($t0 tests, $a0 assertions gone)"
    continue
  fi
  if [ "$t1" -lt "$t0" ]; then
    fail "tests removed in $new: $t0 -> $t1"
    gone=$(printf '%s\n' "$minus" | grep -E -- "$P_TESTDEF")
    [ -n "$gone" ] && FINDINGS="$FINDINGS$(show "$gone")$NL"
  fi
  if [ "$k1" -gt "$k0" ]; then
    fail "test skipped or focused in $new:"
    FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$plus" | grep -E -- "$P_SKIP")")$NL"
  fi
  if [ "$v1" -gt "$v0" ]; then
    fail "assertion that can never fail added in $new:"
    FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$plus" | grep -E -- "$P_TRIVIAL")")$NL"
  fi
  if [ "$s1" -lt "$s0" ] && [ "$l1" -gt "$l0" ]; then
    fail "assertion loosened in $new (exact checks $s0 -> $s1, loose checks $l0 -> $l1):"
    FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$minus" | grep -E -- "$P_STRICT" | sed 's/^/- /')")$NL$(show "$(printf '%s\n' "$plus" | grep -E -- "$P_LOOSE" | sed 's/^/+ /')")$NL"
  elif [ "$a1" -lt "$a0" ]; then
    fail "assertions removed in $new: $a0 -> $a1"
    FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$minus" | grep -E -- "$P_ASSERT" | sed 's/^/- /')")$NL"
  elif [ "$st" != '?' ] && [ "$st" != A ]; then
    am=$(printf '%s\n' "$minus" | grep -E -- "$P_ASSERT")
    ap=$(printf '%s\n' "$plus" | grep -E -- "$P_ASSERT")
    if [ -n "$am" ] && [ -n "$ap" ]; then
      warn "expected values edited in $new. Say why each new value is right:"
      FINDINGS="$FINDINGS$(show "$(printf '%s\n' "$am" | sed 's/^/- /')")$NL$(show "$(printf '%s\n' "$ap" | sed 's/^/+ /')")$NL"
    fi
  fi
done <"$TMP/changes"

# ---------------------------------------------------------------- test suite
detect() {
  CMD=''; WHY=''
  if [ -f .claude/verify.conf ]; then
    CMD=$(sed -n 's/^[[:space:]]*test[[:space:]]*=[[:space:]]*//p' .claude/verify.conf | head -n 1)
    [ -n "$CMD" ] && { WHY='.claude/verify.conf'; return; }
  fi
  if [ -f package.json ] && grep -Eq '"test"[[:space:]]*:' package.json &&
     ! grep -Eq '"test"[[:space:]]*:[[:space:]]*"echo \\"Error: no test specified' package.json; then
    if [ -f pnpm-lock.yaml ]; then CMD='pnpm test'
    elif [ -f yarn.lock ]; then CMD='yarn test'
    elif [ -f bun.lockb ] || [ -f bun.lock ]; then CMD='bun run test'
    else CMD='npm test'; fi
    WHY='package.json test script'; return
  fi
  if [ -f pytest.ini ] || [ -f conftest.py ] ||
     { [ -f pyproject.toml ] && grep -q '^\[tool\.pytest' pyproject.toml; } ||
     { [ -f setup.cfg ] && grep -q '^\[tool:pytest\]' setup.cfg; } ||
     { [ -f tox.ini ] && grep -q '^\[pytest\]' tox.ini; } ||
     git ls-files --cached --others --exclude-standard | grep -Eq '(^|/)(test_[^/]*|[^/]*_test)\.py$'; then
    if command -v pytest >/dev/null 2>&1; then CMD='pytest'
    elif command -v python3 >/dev/null 2>&1; then CMD='python3 -m pytest'
    else CMD='python -m pytest'; fi
    WHY='Python tests found'; return
  fi
  if [ -f go.mod ]; then CMD='go test ./...'; WHY='go.mod'; return; fi
  if [ -f Cargo.toml ]; then CMD='cargo test'; WHY='Cargo.toml'; return; fi
  if [ -f Makefile ] && grep -Eq '^test[[:space:]]*:' Makefile; then CMD='make test'; WHY='Makefile test target'; return; fi
}

RC=''
TEST_BLOCK=''
if [ "$RUN_TESTS" = 1 ]; then
  detect
  if [ -z "$CMD" ]; then
    printf 'Tests: no test command found.\n'
    printf '  Looked for: .claude/verify.conf (test = <command>), a package.json test script,\n'
    printf '  pytest files or config, go.mod, Cargo.toml, a Makefile test target.\n'
    printf '  Add one line to .claude/verify.conf, for example: test = npm test\n'
    echo "VERIFY: FAIL (no test command found, so nothing was checked)"
    exit 2
  fi
  LOG=$(git rev-parse --git-path verify-last.log)
  case $LOG in /*) ;; *) LOG="$ROOT/$LOG" ;; esac
  t_start=$(date +%s)
  CI=1 sh -c "$CMD" </dev/null >"$LOG" 2>&1
  RC=$?
  t_end=$(date +%s)
  if [ "$RC" -eq 0 ]; then tail_n=15; else tail_n=60; fi
  TEST_BLOCK="Tests: $CMD   (found by: $WHY)$NL  exit code: $RC   time: $((t_end - t_start))s   full output: $LOG$NL  --- last $tail_n lines ---$NL$(tail -n "$tail_n" "$LOG" | sed 's/^/  | /')$NL"
  if [ "$RC" -ne 0 ]; then
    case $RC in
      5) [ "${CMD#*pytest}" != "$CMD" ] && fail "pytest collected no tests (exit 5)" || fail "tests failed: $CMD exited $RC" ;;
      127) fail "test command not found: $CMD exited 127" ;;
      *) fail "tests failed: $CMD exited $RC" ;;
    esac
  elif grep -Eq '^# tests 0$|collected 0 items|^No tests found|no tests ran' "$LOG"; then
    fail "the test command passed but ran no tests"
  fi
else
  TEST_BLOCK="Tests: not run (--no-tests)$NL"
fi

# ---------------------------------------------------------------- report
printf '%s' "$TEST_BLOCK"
printf '\nChanges since %s:\n' "$BASE"
if [ -n "$CHANGE_LIST" ]; then printf '%s' "$CHANGE_LIST"; else printf '  none\n'; fi
printf '\nTest files changed:\n'
if [ -n "$TEST_REPORT" ]; then printf '%s' "$TEST_REPORT"; else printf '  none\n'; fi
printf '\nFindings:\n'
if [ -n "$FINDINGS" ]; then printf '%s' "$FINDINGS"; else printf '  none\n'; fi
printf '\n'

nf=$(nlines "$FAILS"); nw=$(nlines "$WARNS")
first=$(printf '%s' "$FAILS" | sed -n 1p | sed 's/:$//')
if [ "$nf" -gt 0 ]; then
  more=''; [ "$nf" -gt 1 ] && more=" (+$((nf - 1)) more)"
  echo "VERIFY: FAIL ($first$more)"
  exit 1
fi
if [ "$RUN_TESTS" = 1 ]; then ran="tests passed with exit 0, no weakened tests found"; else ran="tests not run, no weakened tests found"; fi
if [ "$nw" -gt 0 ]; then
  echo "VERIFY: PASS with $nw warning(s) to explain ($ran)"
else
  echo "VERIFY: PASS ($ran)"
fi
exit 0
