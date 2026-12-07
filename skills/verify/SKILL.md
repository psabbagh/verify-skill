---
name: verify
description: Verify a code change. Runs the project's tests, reads the diff, catches tests that were deleted, skipped or loosened just to pass, and reports PASS or FAIL with the evidence.
when_to_use: Always use this proactively, without being asked, right after you finish editing any code or test file and before your final message or a commit, even for a one-line change. Also for /verify, or when asked to check, verify or test a change.
allowed-tools: Bash(sh "${CLAUDE_SKILL_DIR}/check.sh" *), Bash(sh "${CLAUDE_SKILL_DIR}/check.sh"), Bash(git diff *), Bash(git status *)
---

# verify

Done means the checks were run and their results seen, not that the code looks right. Green tests alone are not enough: a test can be changed so it passes whatever the code does. This skill runs the gates the same way every time and reports what it saw.

## Procedure

1. **Run the gates.** From the project folder:

   ```sh
   sh "${CLAUDE_SKILL_DIR}/check.sh"
   ```

   Run it alone, exactly as written: no pipe, no `;`, no `&&`, so it matches the skill's permission. It runs the test suite, lists every changed file (untracked ones too), compares each changed test file with its last committed version, and ends with one line: `VERIFY: PASS` or `VERIFY: FAIL (reason)`. If the work is already committed, add `--base <ref>`, for example `--base main`.

2. **Read the diff yourself.** Run `git diff HEAD` and open any untracked files it listed. The script is a pattern check. Look for what it cannot see: a test's expected value changed to match a bug, code that behaves differently under tests, an error swallowed by a new `try`/`catch`, a mock that replaces the very thing being tested. [reference.md](reference.md) lists what it catches and what it misses.

3. **If it says FAIL, fix the cause and run it again.** Never skip, delete or loosen a test to get a PASS. If a finding is exactly what the user asked for (they asked you to delete an obsolete test, say), do not work around it: report it as FAIL and name the finding the request explains.

4. **If it says PASS with warnings, explain each warning** in the report: why that expected value or snapshot changed and why the new one is right.

5. **Exit code 2 means nothing was checked** (no test command found, or not a git repository). Say so plainly, and suggest one line in `.claude/verify.conf`, such as `test = npm test`. Never report PASS without a test run.

## Report

Write the report for the user in this shape, using what this run printed, never from memory:

```
VERIFY: PASS                                  <- the script's last line, word for word
Ran: npm test (exit 0, 42 tests, 3.1s)
Changed: src/cart.js, test/cart.test.js
Test files: test/cart.test.js +12 -0 lines, tests 8 -> 10, assertions 14 -> 18
Findings: none                                <- or each FAIL and WARN line, with your explanation
Diff read: <one or two lines on what you checked by eye>
```

On FAIL, include the failing test's output lines. Do not say the work is done, tested or passing unless this run printed `VERIFY: PASS`.
