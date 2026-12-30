<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="packages/website/docs/public/logo-dark.svg">
    <img src="packages/website/docs/public/logo-light.svg" width="36" alt="TLA-swift" align="middle" />
  </picture>
  TLA-swift
</h1>

[![CI](https://github.com/ralphbibera/tla-swift/actions/workflows/ci.yml/badge.svg)](https://github.com/ralphbibera/tla-swift/actions/workflows/ci.yml)
[![Conformance](https://github.com/ralphbibera/tla-swift/actions/workflows/conformance.yml/badge.svg)](https://github.com/ralphbibera/tla-swift/actions/workflows/conformance.yml)
[![Docs](https://github.com/ralphbibera/tla-swift/actions/workflows/docs.yml/badge.svg)](https://github.com/ralphbibera/tla-swift/actions/workflows/docs.yml)
[![Swift 6.0+](https://img.shields.io/badge/Swift-6.0%2B-F05138?style=flat)](https://swift.org)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux-555555?style=flat)](https://github.com/ralphbibera/tla-swift/releases)
[![License](https://img.shields.io/badge/license-Modified%20MIT-blue?style=flat)](LICENSE)

Formally verify Swift code with [TLA+](https://github.com/tlaplus/tlaplus).

TLA-swift translates a subset of Swift into TLA+ and checks it with a zero-JVM Swift implementation of [TLC](https://github.com/tlaplus/tlaplus), SANY, and TLAPM that passes **72,885 / 72,885** recorded TLC conformance checks, with a zero-ARC unboxed typed tier and multi-worker parallel search. It is a Swift spin-off ported from [tla-ts](https://github.com/aidenybai/tla-ts) by Aiden Bai.

[Visit docs](https://ralphbibera.github.io/tla-swift/) · [Releases](https://github.com/ralphbibera/tla-swift/releases)

## How it works

1. Write a rule about your code.
2. TLA-swift asks the Swift compiler what your code does and turns that into a TLA+ module.
3. TLA-swift tries every order of calls up to a limit and prints the shortest one that breaks the rule.

This is app code with no changes for TLA-swift, [Checkout.swift](examples/app-code/Checkout.swift):

```swift
struct Checkout {
  enum Step { case editing, paying, paid }

  private(set) var step = Step.editing
  private(set) var charges = 0
  private(set) var error: String?

  mutating func pay() {
    guard step != .paying else { return }
    step = .paying
    error = nil
  }

  mutating func finish() {
    guard step == .paying else { return }
    charges += 1
    step = .paid
  }

  mutating func fail(_ message: String) {
    guard step == .paying else { return }
    error = message
    step = .editing
  }
}
```

And this is the rule, in its own file:

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool {
  checkout.charges <= 1
}
```

Running `tla Checkout.swift CheckoutRules.swift` shows how a customer is charged twice, and exits with status `12`:

```text
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
state = [step |-> [t |-> "editing"], error |-> [t |-> "none"], charges |-> 0]

State 2: <pay line 278, col 3 to line 279, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 0]

State 3: <finish line 283, col 3 to line 284, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 1]

State 4: <pay line 278, col 3 to line 279, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 1]

State 5: <finish line 283, col 3 to line 284, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 2]
```

Not all Swift is supported yet. Each run names the functions it left out and why. [Check your app code](https://ralphbibera.github.io/tla-swift/app-code) explains what a pass covers.

For a model with top-level variables, races and temporal rules, see [examples/swift-source/](examples/swift-source/) for runnable examples covering races, transfers, bounded queues, actor reentrancy, and inductive proofs.

## Install

Paste this prompt into your coding agent:

```text
Read https://ralphbibera.github.io/tla-swift/llms.txt, then use TLA-swift to formally verify the Swift code in this project. Show me each violation it finds with the steps that cause it, and ask before you change any code.
```

Install the latest release binary (macOS arm64, Linux x86_64, Linux arm64):

```shell
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

Add the `TLA` library to a Swift package:

```swift
dependencies: [
  .package(url: "https://github.com/ralphbibera/tla-swift", from: "0.1.0")
]
```

Or build from source with Swift 6.0+:

```shell
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -c release -j 4
```

## CLI

```shell
# check app code against the rules in a second file
tla Checkout.swift CheckoutRules.swift

# translate a Swift model to TLA+ and check it
tla counter.swift

# check every Swift file in a directory together
tla Models/

# check a TLA+ spec with its sibling Counter.cfg
tla Counter.tla

# prove a TLA+ module or a Swift file's invariants using installed provers
tla tlapm Module.tla
tla tlapm ledger.swift

# compare two Swift functions for equivalence
tla same a.swift:f b.swift:g
```

`tla tlapm` runs the proof manager in process using provers on your `PATH` (Z3, Zenon, Isabelle, LS4), with no installed TLAPS needed. [Proving](https://ralphbibera.github.io/tla-swift/proving) documents backend setup.

## Docs

- [Check your first file](https://ralphbibera.github.io/tla-swift/quickstart) — walk through a counter violation and fix
- [Check your app code](https://ralphbibera.github.io/tla-swift/app-code) — unmodified structs, rules in a second file, and what a pass means
- [State and actions](https://ralphbibera.github.io/tla-swift/state-and-actions) — `var`, `let`, structs, enums, closures, and guards
- [Invariants and checks](https://ralphbibera.github.io/tla-swift/invariants) — `@always` invariants, checks, and error handling
- [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds) — default domains, `@range`, `@values`, `@maxLength`, and stdlib support
- [Temporal properties](https://ralphbibera.github.io/tla-swift/temporal-properties) — `@eventually`, `@fair`, `@strongFair`, `@view`, `@symmetric`, and `@refines`
- [CLI reference](https://ralphbibera.github.io/tla-swift/cli) — every flag, input form, and exit status
- [API reference](https://ralphbibera.github.io/tla-swift/api) — `TLA.compile`, `TLA.check`, `TLA.prove`, and result types
- [Limits](https://ralphbibera.github.io/tla-swift/limits) — bounds and unsupported Swift constructs

## Benchmarks

Median of 3 release runs (wall time including startup, `-noGenerateSpecTE`) on Apple M4, macOS 27.0.1, Apple Swift 6.4.2, and Bun 1.4.5. Every configuration reports identical state counts and exits `0`.

| Model | Generated / distinct | Typed (1w) | Typed (4w) | General (1w) | tla-ts (1w) |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Counter3D](.github/benchmarks/Counter3D.tla) | 195,113 / 195,112 | 0.039 s | 0.072 s | 0.496 s | 0.108 s |
| [TwoPhase](.github/benchmarks/TwoPhase.tla) | 83,689 / 21,073 | 0.043 s | 0.023 s | 0.501 s | 0.117 s |
| [ChooseFns](.github/benchmarks/ChooseFns.tla) | 279,937 / 46,656 | 0.047 s | 0.031 s | 0.618 s | 0.119 s |
| Commit | 2,304,538 / 282,251 | 0.538 s | 0.203 s | 10.420 s | 0.234 s |
| Philosophers | 524,551 / 128,889 | 0.179 s | 0.071 s | 2.778 s | 0.179 s |
| Queue | 87,361 / 44,044 | 0.030 s | 0.029 s | 0.353 s | 0.111 s |

See [Benchmarks](https://ralphbibera.github.io/tla-swift/benchmarks) for full notes and rerun commands.

## Development and contributing

Enable the Git hooks once per clone, then build and test:

```shell
git config core.hooksPath .githooks
swift build -j 2
swift test --parallel
```

The docs site lives in `packages/website` (Node 24):

```shell
npm --prefix packages/website ci
npm --prefix packages/website run dev
```

See [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), and [AGENTS.md](AGENTS.md).

## License

See [LICENSE](LICENSE) for the modified MIT license and third-party notices for the bundled TLA+ modules.
