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

Run `tla Checkout.swift CheckoutRules.swift` to check the original Swift code against a rule in a separate file. You need a Swift 6 toolchain with `swiftc` on your PATH.

TLA-swift compiles Swift to SIL, translates it to TLA+ and checks the model in Swift. It is a port of [tla-ts](https://github.com/aidenybai/tla-ts). It runs without a JVM.

## Try the checkout example

After [installation](https://ralphbibera.github.io/tla-swift/installation), run this from the repository root.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
state: Checkout
actions: Checkout.pay(), Checkout.finish(), Checkout.fail(_:)
rules: chargesOnce
NOT COVERED by this result: code in the module that calls Checkout.init(step:charges:error:)
tla-swift calls 4 of the 5 functions that can make or change Checkout: the lines above say why it calls none of the others
search: every order of up to 6 calls
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
state = [step |-> [t |-> "editing"], error |-> [t |-> "none"], charges |-> 0]

State 2: <pay line 172, col 3 to line 173, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 0]

State 3: <finish line 177, col 3 to line 178, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 1]

State 4: <pay line 172, col 3 to line 173, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 1]

State 5: <finish line 177, col 3 to line 178, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 2]
```

The customer can pay again after the first charge. The command exits with status 12. The trace comes from [Checkout.swift](examples/app-code/Checkout.swift) and this [rule](examples/app-code/CheckoutRules.swift).

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool {
  checkout.charges <= 1
}
```

[Quickstart](https://ralphbibera.github.io/tla-swift/quickstart) shows the fix. Read the search bound and any `NOT COVERED` lines before relying on a passing result.

## Benchmarks

These three TLA+ models ship with [tla-ts](https://github.com/aidenybai/tla-ts/tree/15a97a1d6121c510acdf4bb942bef34030910605/packages/tla-ts/benchmarks). Times include startup and show the median of three runs on an Apple M4. All runs agreed on generated and distinct state counts. Swift compilation and SIL translation are outside this measurement.

The first three timing columns disable trace exploration output with `-noGenerateSpecTE`. The last column keeps Swift's default trace settings. Eligible models use typed search in both modes.

| Model | Workers | Distinct states | TLC | TLA-ts | TLA-swift | Swift default |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Queue | 1 | 44,044 | 0.514 s | 0.220 s | 0.047 s | 0.031 s |
| Queue | 4 | 44,044 | 0.629 s | 0.184 s | 0.027 s | 0.028 s |
| Philosophers | 1 | 128,889 | 1.009 s | 0.199 s | 0.198 s | 0.206 s |
| Philosophers | 4 | 128,889 | 0.609 s | 0.215 s | 0.072 s | 0.073 s |
| Commit | 1 | 282,251 | 4.140 s | 0.255 s | 0.541 s | 0.548 s |
| Commit | 4 | 282,251 | 1.772 s | 0.241 s | 0.250 s | 0.263 s |

[Reproduce the measurements](https://ralphbibera.github.io/tla-swift/benchmarks) with the [benchmark runner](scripts/benchmark.mjs).

### Seven more models from TLA+ Examples

Both checkers matched the state counts on all ten models in the tla-ts README. These additional measurements use one worker, one run per checker and `-noGenerateSpecTE`. Some runs overlapped with other work. [Run the full comparison](scripts/benchmark-examples.mjs) to check counts and peak resident memory.

| Model | Generated | Distinct | TLA-ts (s) | Swift (s) | TLA-ts peak MiB | Swift peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| GameOfLife | 131,072 | 65,536 | 0.600 | 36.97 | 97.8 | 62.9 |
| MCBakery | 3,403,584 | 655,200 | 1.559 | 25.45 | 148.4 | 223.3 |
| MCLamportMutex | 2,729,079 | 724,274 | 1.717 | 43.74 | 154.0 | 261.0 |
| MCbtree | 2,820,091 | 374,727 | 1.640 | 33.75 | 193.3 | 169.2 |
| EWD840 | 4,615,557 | 172,286 | 2.050 | 79.65 | 249.1 | 242.4 |
| FastPaxos | 320,053 | 25,617 | 1.032 | 189.85 | 115.6 | 59.3 |
| PaxosCommit | 16,959,159 | 1,321,761 | 9.238 | 184.72 | 233.5 | 1215.8 |

## More

- [Check app code](https://ralphbibera.github.io/tla-swift/app-code)
- [Check a TLA+ specification](https://ralphbibera.github.io/tla-swift/checking-tla)
- [Prove invariants for completed calls](https://ralphbibera.github.io/tla-swift/proving)
- [Limits](https://ralphbibera.github.io/tla-swift/limits)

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
