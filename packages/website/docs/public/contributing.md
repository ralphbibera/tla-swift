# Contributing

Run `git config core.hooksPath .githooks` once per clone. The hooks check staged changes, commit messages and every commit you push.

Test what you changed with `swift test --filter <YourTests>` or replay the affected conformance folder. Code must compile with Swift 6.0.3 and later on Linux and macOS. Never weaken a test to make it pass.

Push small commits straight to `main`. No pull requests. Start with a clean tree.

```sh
git fetch origin
git rebase origin/main
git push origin HEAD:main
```

GitHub runs the full suite on every push. If a case stops passing, fix the regression or revert the change before the next push. If main CI is red, use `TLA_FIX_MAIN=1` only for the repair.

## Run the conformance suites

The conformance tool compares the checker with recorded TLC output from tla-ts. It runs the fixtures bundled in `packages/conformance/test/tlc` by default:

```shell
swift build
swift run conformance
```

Pass the tla-ts test corpus to replay more cases:

```shell
.build/debug/conformance --timeout 3 --limit 300 \
  /path/to/tla-ts/packages/conformance/test/tlc/expressions
```

`--limit` counts contexts, not files. The tool prints the first differing line or exit code for each failure and exits nonzero if any case fails. Copy the four smoke fixtures in `packages/conformance/test/tlc` as examples of the expected layout.

You can also check the repository's own TLA+ modules and Swift examples by hand:

```shell
.build/debug/tla examples/swift-source/Counter.swift
.build/debug/tla examples/swift-source/Race.swift
```

## Match the reference tools

TLA-swift ports tla-ts, which ports TLC, SANY and tlapm. Read the matching tla-ts source before changing a port; when it leaves a question open, check TLC's source. These rules govern every change:

- Match tla-ts, and through it TLC, SANY and tlapm. Compare output byte for byte.
- Never copy a reference bug. Where the reference gives a wrong answer, crashes or hangs, stay correct, mark the place with a one-line `// Deviation from <tool>: ...` comment, and add a test.
- Never port unsound reference behavior.
- Never add a default or inference that lets a buggy spec or buggy Swift code pass. If Swift code can't be translated, skip or refuse it and say why.
- Never write a solver in Swift. Run the installed provers; if one isn't installed, name it and never count its obligation as proved.
- Take a test's expected values from the reference tool's output. A bug fix comes with a test that fails without it.

Any other difference from the reference is a bug to fix. [Compatibility with TLC and tlapm](/tlc-compatibility) lists the known gaps today.

## Commit messages

Use conventional commits: `type(scope): summary`, in the imperative, with no period at the end. The types are `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci` and `chore`.

```
feat(parser): parse LET and IN
fix(checker): compare records by field
docs(website): write the errors page
```

Keep each commit to one concern. Never force push.

## Next step

Read `AGENTS.md` in the repository root for the full style guide. Then pick a gap from the [compatibility page](/tlc-compatibility) and run the conformance tool to see it.
