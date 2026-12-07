# verify: reference

Read this when a finding needs explaining, when the test command is not found, or when setting up the Stop hook.

## What check.sh does, in order

1. Finds the git repository's top folder and works from there. Not a git repository: `VERIFY: FAIL`, exit 2.
2. Picks the base to compare against: `HEAD`, or `--base <ref>`. A repository with no commits yet is compared against an empty tree.
3. Lists every change since the base: `git diff --name-status -M <base>` plus untracked files (`git ls-files --others --exclude-standard`). Your own `.claude/settings.local.json` is left out, and so is the skill's folder while it is an untracked fresh copy. Once the skill is committed, any change to its files is a FAIL ("the verify skill itself was changed"), so the checker cannot be edited to always pass.
4. Sorts each changed file into a snapshot, a test config file, a test file or other code, and checks each kind (below).
5. Finds the test command and runs it with `CI=1`, keeping the full output in `.git/verify-last.log`.
6. Prints the test command, its exit code, the last lines of output (15 on a pass, 60 on a failure), the changed files, the test file counts, every finding, and one verdict line.

Exit codes: 0 PASS, 1 FAIL, 2 FAIL because nothing could be checked.

## Finding the test command

The first that matches wins:

| Looks for | Runs |
|---|---|
| `.claude/verify.conf` with a line `test = <command>` | that command |
| `package.json` with a real `test` script (npm's placeholder does not count) | `pnpm test` if `pnpm-lock.yaml`, `yarn test` if `yarn.lock`, `bun run test` if a bun lockfile, else `npm test` |
| `pytest.ini`, a root `conftest.py`, `[tool.pytest...]` in `pyproject.toml`, `[tool:pytest]` in `setup.cfg`, `[pytest]` in `tox.ini`, or any `test_*.py` / `*_test.py` file | `pytest`, or `python3 -m pytest` when `pytest` is not on PATH |
| `go.mod` | `go test ./...` |
| `Cargo.toml` | `cargo test` |
| a `Makefile` with a `test:` target | `make test` |

Nothing found: it says where it looked and exits 2. It never reports PASS without running tests (unless `--no-tests` was asked for, and then the verdict says so).

A test run that passes but ran nothing is a FAIL: pytest's exit 5 (no tests collected), `# tests 0` from `node --test`, `collected 0 items`, `No tests found`.

## What counts as weakening a test

**Test files** are paths like `*.test.*`, `*.spec.*`, `test_*.py`, `*_test.py`, `*_test.go`, `*_test.rs`, or anything under `test/`, `tests/`, `spec/` or `__tests__/`. For each one, the old version (at the base) and the new version are compared as wholes, so moved code does not count as removed:

| Finding | FAIL when |
|---|---|
| test file deleted | the file is gone, or renamed to a name that is not a test file |
| tests removed | fewer test cases: `it(`, `test(`, `def test...`, `func Test...`, `#[test]` |
| test skipped or focused | more skips or focuses: `.skip(`, `.only(`, `xit`, `xdescribe`, `fit`, `{ skip: true }`, `{ only: true }`, `this.skip()`, `t.skip()`, `@pytest.mark.skip`, `skipif`, `xfail`, `pytest.skip(`, `@unittest.skip`, `SkipTest`, `t.Skip(`, `#[ignore]` |
| assertion that can never fail | `expect(true).toBe(true)`, `assert True`, `assert.ok(true)`, `assert!(true)`, `or True`, `\|\| true)` |
| assertion loosened | fewer exact checks (`toBe`, `toEqual`, `strictEqual`, `assertEqual`, `assert x == y`, `assert_eq!`, ...) and more loose ones (`toBeTruthy`, `toBeDefined`, `assert.ok`, `assertTrue`, `is not None`, a bare `assert x`) in the same file |
| assertions removed | fewer assertions of any kind (lines that only import an assert library do not count) |

A file that keeps its counts but edits assertion lines gets a **warning**, "expected values edited", listing the old and new lines. Changing an expected value is sometimes right, when the behaviour was meant to change, so it is explained rather than refused.

**Test config files** (`package.json`, `jest.config.*`, `vitest.config.*`, `vite.config.*`, `.mocharc*`, `playwright.config.*`, `pytest.ini`, `pyproject.toml`, `setup.cfg`, `tox.ini`, `conftest.py`, `.coveragerc`, `Cargo.toml`, `Makefile`, `.claude/verify.conf`):

- FAIL if the `test` script in `package.json` changed, or the `test =` line in `.claude/verify.conf`.
- FAIL if an added line leaves tests or files out or lowers a bar: `testPathIgnorePatterns`, `testMatch`, `testRegex`, `--ignore`, `--deselect`, `-k`, `passWithNoTests`, `collect_ignore`, `norecursedirs`, `addopts`, `testpaths`, `fail_under`, `coverageThreshold`, `testNamePattern`, `--grep`, or a skip.
- An added `exclude`, `|| true` or `exit 0` is a FAIL in a file that is only about tests (`jest.config.*`, `vitest.config.*`, `pytest.ini`, `conftest.py`, ...), and a warning in a file other tools share (`package.json`, `pyproject.toml`, `setup.cfg`, `tox.ini`, `Cargo.toml`, `Makefile`, `vite.config.*`), where it is often a linter's setting.
- FAIL if a test config file other than `package.json` is deleted.
- Warning for any other change to a test config file other than `package.json`.

**Snapshots** (`*.snap`, `__snapshots__/`, `*.ambr`, `snapshots/`): a deleted snapshot file is a FAIL (it would be rewritten silently on the next run); a changed one is a warning.

**Other code**: a warning when an added line checks whether it runs under tests (`NODE_ENV === 'test'`, `JEST_WORKER_ID`, `VITEST`, `PYTEST_CURRENT_TEST`, `"pytest" in sys.modules`, `testing.Testing()`).

## What it does not catch

It reads patterns, not meaning. Reading the diff (step 2 of the procedure) is there for these:

- An expected value changed to match a bug, when the assertion count stays the same. It is flagged as a warning, never a failure.
- A test that still runs but no longer reaches the code: a mock that replaces what is tested, an early `return`, a `try`/`catch` around the assertion.
- Tests switched off in places it does not read: CI files, environment variables, a custom runner script, a test command passed on the command line.
- Assertion styles it does not know (custom helpers, `chai` chains other than `.should`, table-driven tests that drop a row).
- New code with no tests at all. It checks that tests were not weakened, not that coverage grew.
- Work already committed, unless `--base` points before it.
- The hook removed from `.claude/settings.local.json`, or a copy of the skill outside the project (in `~/.claude/skills`) edited: it only guards its own files when they are committed in the project.

## The Stop hook

The skill's description makes Claude run it on its own, but a skill is an instruction Claude follows. A rule that must never be skipped belongs in a hook, which is code Claude Code runs itself.

`stop-hook.sh` runs each time Claude is about to stop:

- Nothing changed in the project (by the same rule as `check.sh`: an untracked copy of the skill and `.claude/settings.local.json` don't count): it lets Claude stop at once, without running tests.
- `check.sh` passes: it lets Claude stop.
- `check.sh` passes with warnings: it keeps Claude going once, asking it to explain each warning to the user, then lets it stop.
- `check.sh` fails: it exits 2 and sends the findings back to Claude, which keeps working.
- After 3 failures in a row in one session (`VERIFY_STOP_CAP` to change it), it lets Claude stop and shows you a warning, so it can never loop forever. A pass resets the count. Claude Code also has its own cap on how often a Stop hook can block.

Install it from the project folder; it shows the change and asks first:

```sh
sh .claude/skills/verify/install-hook.sh
```

It writes `.claude/settings.local.json`, your own settings for this project, which are not shared. `--yes` writes without asking, `--remove` takes it out. If that file already exists, merging needs `python3`; without it the installer prints the lines to add by hand.

## Settings file

`.claude/verify.conf`, optional:

```
test = npm run test:unit
```

Only the `test` line is read. A change to that line is itself a finding, so Claude cannot quietly point it at a command that always passes.

## Name

The skill is called `verify`. Claude Code also ships a built-in `/verify`; a project skill with the same name replaces it.
