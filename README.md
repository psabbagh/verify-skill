# verify

**A Claude Code skill that checks Claude's work before it says it is done.** After Claude changes code, it runs your tests, reads the diff, makes sure no test was deleted, skipped or loosened just to pass, and reports PASS or FAIL with the evidence: the command it ran, the exit code, the output, and which test files changed and how.

Claude uses it on its own after a code change, and you can run it any time with `/verify`. An optional Stop hook makes it a rule rather than a habit: Claude can't finish while the check fails. In real runs, Claude used the skill unasked after 3 of 3 code changes, but not after a comment-only edit; the hook caught that case.

It follows the verification skill lesson in Anthropic's [Claude Code in Action](https://academy.claude.com/courses/claude-code-in-action/verification-skills) course: run the tests, read the diff, check no test was weakened, report with proof.

Tested with npm test scripts (`node --test` and vitest) and pytest. It also picks up pnpm, yarn and bun test scripts, `go test`, `cargo test` and a Makefile `test` target, or runs any command you set. Needs only `git` and your own test tool.

## Install

Download it once, then copy the `skills/verify` folder into your project's `.claude/skills` folder. From your project's folder:

```sh
git clone https://github.com/psabbagh/verify-skill.git ~/verify-skill
```

```sh
mkdir -p .claude/skills
cp -R ~/verify-skill/skills/verify .claude/skills/
```

Commit it, and everyone on the project gets it. To have it in every project on your computer instead, copy it to `~/.claude/skills/`. Then start a new Claude Code session.

Optional, the Stop hook (it shows the change and asks before writing your `.claude/settings.local.json`):

```sh
sh .claude/skills/verify/install-hook.sh
```

## Use

Nothing to do: change code with Claude as usual, and it runs the check before calling the work done. Or type `/verify`. Or run the check yourself:

```sh
sh .claude/skills/verify/check.sh
```

The last line is the verdict:

```
VERIFY: FAIL (test skipped or focused in test/cart.test.js)
```

If it can't find your test command, add one line to `.claude/verify.conf`:

```
test = npm run test:unit
```

## Before every commit

Keep the folder named `verify`. Since Claude Code v2.1.286, when a session starts with a skill named `verify` in your project or home folder, Claude runs it right before each commit, except when only docs or tests changed ([Claude Code docs](https://code.claude.com/docs/en/skills), "Run your checks before each commit").

We tested it with Claude Code 2.1.335 on a small project with one test switched to `test.skip`, asking Claude only to commit the changes. Named `verify`, the skill ran before the commit in 2 of 2 runs, reported `VERIFY: FAIL`, and Claude did not commit. The same skill under another name was not run, and the skipped test was committed both times.

In a project where it is installed, this skill replaces Claude Code's built-in `/verify`, which builds and runs your app to see a change working instead of running your tests.

## What it catches

- Failing tests, and a test run that passes but ran nothing.
- A test file deleted, or test cases removed.
- A test skipped or focused: `.skip`, `.only`, `xit`, `{ skip: true }`, `@pytest.mark.skip`, `xfail`, `t.Skip`, `#[ignore]` and more.
- An assertion removed, loosened (`toBe(5)` to `toBeTruthy()`, `assert x == 5` to `assert x`) or made always true (`assert True`).
- Tests or files left out in config (`testPathIgnorePatterns`, `-k`, `--deselect`, `addopts`, `passWithNoTests`, an `exclude` in a test-only config file), or the test command changed.
- The committed skill itself edited, so it can't be made to always pass.
- A snapshot file deleted. A rewritten snapshot, an edited expected value, or code that checks whether it runs under tests is a warning Claude must explain.

## What it doesn't

It reads patterns, not meaning. It won't see an expected value changed to match a bug (it warns, it can't know), a mock that replaces the code under test, tests switched off in CI files or environment variables, or new code with no tests at all. The skill tells Claude to read the diff itself for those. The full list is in [reference.md](skills/verify/reference.md).

## Files

| File | What it does |
|---|---|
| `skills/verify/SKILL.md` | The skill: its name, the description that makes Claude use it, and the steps |
| `skills/verify/reference.md` | The detail Claude reads only when it needs it |
| `skills/verify/check.sh` | Runs every gate and prints the verdict |
| `skills/verify/stop-hook.sh` | The optional Stop hook |
| `skills/verify/install-hook.sh` | Adds or removes the Stop hook, with your consent |
| `tests/run.sh` | The test suite for all of the above |

## Tests

```sh
sh tests/run.sh
```

It builds a small Node project and a small Python project in a temporary folder, makes one change per case (a failing test, a deleted test, a skip, a loosened assertion, an excluded file, an honest change that must pass, and more), and checks the verdict and the reason for each. The Python cases need `pytest` on your PATH; `SKIP_PYTHON=1` leaves them out. `SH=dash sh tests/run.sh` runs the check under a strict POSIX shell.

## Licence

MIT
