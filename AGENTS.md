tla-swift is a Swift port of [tla-ts](https://github.com/aidenybai/tla-ts). It interprets and model checks TLA+ specs, and checks Swift code directly, without the JVM. `packages/tla-swift` is the library and the `tla` command. `packages/tla-swift/tests` holds its unit tests, `packages/conformance` replays recorded TLC output, and `packages/website` is the docs site.

Before you implement anything, read the matching tla-ts source file. When it leaves a question open, clone `tlaplus/tlaplus` and search TLC's source. Do not rely on memory or assumptions.

## Rules

- Match tla-ts, and through it TLC, SANY and tlapm. Compare output byte for byte.
- Never copy a reference bug. Where TLC gives a wrong answer, crashes or hangs, tla-ts stays correct, and so do we. A fixture's `correct:` block records this and wins over its recording. Mark the place with a one-line `// Deviation from <tool>: ...` comment and add a test. Any other difference is a bug to fix.
- Never port unsound reference behavior, such as tlapm's equality of sets that checks only the first inclusion.
- Never add a default or inference that lets a buggy spec or buggy Swift code pass. If Swift code can't be translated, skip or refuse it and say why.
- Never write a solver in Swift. Run the installed provers. If one isn't installed, name it, and never count its obligation as proved.
- Never special-case a fixture's name, edit a recording, or skip a failing test.
- Keep the public API small. Justify every new `public`.
- Throw named errors and let them propagate.
- Do not add timeouts unless asked.

## Ported code

- Mirror tla-ts function for function, with one Swift file per TypeScript file. Do not restructure a ported algorithm or merge functions that are separate there.
- Before you add a type or helper, search `src` for it. Never add a second version of one that exists. Replace a stub when the real code lands.
- Short names that mirror upstream may stay in dense numeric code. Use descriptive names elsewhere.
- Treat creation and iteration order as output. Never let the order of a Swift `Dictionary` or `Set` reach a message, a trace, a state count or a solver file, because it changes on every run.
- JavaScript and Swift differ. Check integer overflow, integer division of negative numbers, UTF-16 against `Character` indexing, and reference identity (`===` and `WeakMap`) when you port a line that depends on them.

## Verifying changes

Run `git config core.hooksPath .githooks` once per clone. The hooks check staged changes, commit messages and every commit you push.

Format with `swift run scripts format`, which runs swift-format with `.swift-format`. The pre-commit hook and CI check it with the Swift 6.4 formatter.

Test what you changed with `swift test --filter <YourTests>` or replay the affected conformance folder. Code must compile with Swift 6.0.3 and later on Linux and macOS. Never weaken a test to make it pass.

Push small commits straight to `main`. No pull requests. Start with a clean tree.

```sh
git fetch origin
git rebase origin/main
git push origin HEAD:main
```

To test a large merge on GitHub first, push it to a temporary `swarm-*` branch and delete the branch afterwards:

```sh
git push origin HEAD:refs/heads/swarm-topic
gh workflow run ci.yml --ref swarm-topic
gh workflow run conformance.yml --ref swarm-topic
git push origin --delete swarm-topic
```

GitHub runs the full suite on every push, unless the same commit already passed on a branch. If a case stops passing, fix the regression or revert the change before the next push. If main CI is red, use `TLA_FIX_MAIN=1` only for the repair.

## Commits

Use conventional commits: `type(scope): summary`, in the imperative, with no period at the end. Types are `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci` and `chore`.

Examples: `feat(parser): parse LET and IN`, `fix(checker): compare records by field`.

Keep each commit to one concern. Never force push.

## Style

- Keep code simple. Build for the inputs that exist, with no speculative options or guards.
- Remove unused code: parameters, fields, branches and options nobody passes.
- Prefer `let` and early returns. Prefer structs and enums. Use a final class where identity or sharing matters.
- Model variants as an `enum` with associated values, not as optional fields.
- Avoid `!`, `try!`, `as!` and `Any`. Do not use `try?` to hide an error.
- Do not add `@unchecked Sendable` or `nonisolated(unsafe)` without a one-line reason.
- Start function names with a verb and booleans with `is`, `has`, `should` or `did`.
- Do not extract a helper that is used once, unless its name makes the caller clearer.

## Structure

- Group code by feature, such as `src/sany` or `src/prover`, not by layer.
- File names must be unique within the Swift target, because SwiftPM refuses two files with the same name.
- Do not keep mutable state at module level. Pass it, or keep it in the check session.
- Put decisions in functions that return a value. Keep file reads, printing and exit codes in the caller.
- Validate input where it enters, then trust the types.
- Fix the root cause. Do not hide a bad state with a guard, a clamp or a retry.
- Do not recurse on user input without a bound.

## Comments

Aim for no comments. Keep only a tool directive, one line on a quirk that a reader would otherwise "fix", a `// Deviation from <tool>: ...` line, or an issue link. Do not describe what a function is, narrate steps, or leave commented-out code.

## Performance

- The checker and the evaluator are hot. On a path that runs per state or per term, avoid new allocations, closures, array copies, existentials and string building.
- Prefer flat arrays indexed by integer id to dictionaries of objects.
- Measure a release build before and after, and give the numbers.

## Refactors

A refactor changes no output. Messages, numbers, evaluation order, iteration order and error types stay exactly as they are.

## Testing

- Test behavior, not implementation. Avoid mocks, and keep tests deterministic.
- Take expected values from TLC's or tla-ts's output. A bug fix comes with a test that fails without it.
- Remove the temporary files a test creates.

## Documentation

Run every command and example you show, and paste its real output. Say plainly what is not supported. Keep the README short, and put the rest in `packages/website/docs`.
