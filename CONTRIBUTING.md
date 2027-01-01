# Contributing

Thank you for contributing to TLA-swift. Fork the repository and open a pull request with one concern. For a large change, open an issue first. Everyone who takes part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Prerequisites

- Swift 6.0.3 or later (macOS 13+ or Linux Ubuntu 24.04)
- Optional: Z3, Zenon, Isabelle, and LS4 on `PATH` for `tla tlapm` proof tests
- Optional: Node 24 for building the VitePress site in `packages/website`

## Setup

Enable the repository Git hooks once per clone:

```shell
git config core.hooksPath .githooks
```

The hooks enforce conventional commit messages, block secrets and home-directory paths, and prevent accidental temporary artifacts or forced operations in Swift files.

## Build and verify

```shell
# Build library, CLI, conformance runner, scripts, and tests
swift build --build-tests -j 2

# Run all unit tests (TLATests, ConformanceTests, ScriptsTests)
swift test --skip-build --parallel

# Run targeted tests while iterating
swift test --filter TypedTierTests

# Run differential checks
.build/debug/scripts compare-typed --count 2000
.build/debug/scripts compare-swift
.build/debug/scripts compare-async --count 50

# Replay bundled TLC smoke fixtures
swift run conformance

# Verify documentation examples and mirrors
node packages/website/scripts/llms.mjs
.build/debug/scripts check-docs
TLA_BIN=$(pwd)/.build/debug/tla npm --prefix packages/website run check:examples
```

To replay the wider TLC conformance corpus from `tla-ts`, pass its directory to `.build/debug/conformance`:

```shell
.build/debug/conformance --timeout 3 --limit 300 \
  /path/to/tla-ts/packages/conformance/test/tlc/expressions
```

## Rules for reference parity

TLA-swift ports `tla-ts`, which ports TLC, SANY, and TLAPM. Read the matching upstream source before changing ported code.

- Match `tla-ts`, TLC, SANY, and TLAPM byte for byte.
- Never copy a reference bug or unsound rule. Mark every intentional fix with a one-line `// Deviation from <tool>: ...` comment and add a test.
- Never add a default or inference that lets a buggy spec or buggy Swift program pass.
- Never write a solver in Swift; call installed provers and name any missing backend.
- Take expected test values from the reference output. Every bug fix needs a test that fails without it.

## Commit format and code style

Use conventional commits (`type(scope): imperative summary`, no trailing period, lowercase starting verb, max 100 characters):

```text
feat(parser): parse LET and IN
fix(checker): compare records by field
docs(site): refresh benchmark timings
```

Keep changes focused on one concern, compile cleanly under Swift 6.0.3+ on both Linux and macOS, keep `LICENSE` untouched as the only license file, and read [AGENTS.md](AGENTS.md) for the full style guide.

See the [contributing docs](https://ralphbibera.github.io/tla-swift/contributing) for additional details.
