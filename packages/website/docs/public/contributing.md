# Contributing

This page shows how to set up the TLA-swift repository, run its checks and follow its rules for changes. The rules come from the repository's `AGENTS.md`.

## Set up the repository

The package needs a Swift 6 toolchain. It uses `swift-tools-version: 6.0`, declares macOS 13 or later, and is built on Linux and macOS. Clone [the repository](https://github.com/ralphbibera/tla-swift), then build and test:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build
swift test
```

`packages/tla-swift` is the library and the `tla` command. Its unit tests are in `packages/tla-swift/tests`. `packages/conformance` replays recorded TLC output, and `packages/website` is the documentation site.

To build the docs site:

```shell
cd packages/website
npm ci
npm run build
```

## Run the checks before you finish

Run the package build, the tests and the docs site before you push:

```shell
swift build
swift test
cd packages/website && npm ci && npm run build
```

While you edit, `swift build` and `swift test --filter <YourTests>` are enough. Rebase on `origin/main` and build again before the push; two changes can compile alone and fail together.

The docs have their own example checker. It runs the `tla` commands that appear next to output blocks in the Markdown pages:

```shell
cd packages/website
TLA_BIN="$PWD/../../.build/debug/tla" npm run check:examples
```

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

## Name branches and commits

Push small commits straight to `main`. Use conventional commits: `type(scope): summary`, in the imperative, with no period at the end. The types are `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci` and `chore`.

```
feat(parser): parse LET and IN
fix(checker): compare records by field
docs(website): write the errors page
```

Keep each commit to one concern. Never force push.

## Next step

Read `AGENTS.md` in the repository root for the full style guide. Then pick a gap from the [compatibility page](/tlc-compatibility) and run the conformance tool to see it.
