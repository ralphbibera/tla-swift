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

Run `tla Checkout.swift CheckoutRules.swift` to check the original Swift code against a rule in a separate file.

TLA-swift compiles Swift to SIL, translates it to TLA+ and checks the model in Swift. It is a port of [tla-ts](https://github.com/aidenybai/tla-ts). It runs without a JVM.

## Install

Paste this prompt into your coding agent:

```text
Read https://ralphbibera.github.io/tla-swift/llms.txt, then use TLA-swift to check the Swift code in this project. Show me each violation it finds with the calls that cause it, and ask before you change any code.
```

Or install it yourself on macOS (Apple silicon) or Linux:

```shell
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

Checking Swift code needs a Swift 6 toolchain with `swiftc` on your PATH. [Installation](https://ralphbibera.github.io/tla-swift/installation) covers direct downloads, the Swift package and building from source.

## Try the checkout example

Run this from the root of a clone of this repository.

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
/\ step = "editing"
/\ charges = 0
/\ error = nil

State 2: <pay>
/\ step = "paying"
/\ charges = 0
/\ error = nil

State 3: <finish>
/\ step = "paid"
/\ charges = 1
/\ error = nil

State 4: <pay>
/\ step = "paying"
/\ charges = 1
/\ error = nil

State 5: <finish>
/\ step = "paid"
/\ charges = 2
/\ error = nil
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

These three TLA+ models ship with [tla-ts](https://github.com/aidenybai/tla-ts/tree/15a97a1d6121c510acdf4bb942bef34030910605/packages/tla-ts/benchmarks). Times include startup and show the median of three runs on an Apple M4. All runs agreed on generated and distinct state counts. Other work kept the load average between 9 and 11 on 10 cores. Swift compilation and SIL translation are outside this measurement.

The first three timing columns disable trace exploration output with `-noGenerateSpecTE`. The last column keeps Swift's default trace settings. Eligible models use typed search in both modes.

| Model | Workers | Distinct states | TLC | TLA-ts | TLA-swift | Swift default |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Queue | 1 | 44,044 | 0.603 s | 0.226 s | 0.034 s | 0.035 s |
| Queue | 4 | 44,044 | 0.659 s | 0.243 s | 0.035 s | 0.036 s |
| Philosophers | 1 | 128,889 | 1.437 s | 0.287 s | 0.161 s | 0.162 s |
| Philosophers | 4 | 128,889 | 0.838 s | 0.244 s | 0.129 s | 0.127 s |
| Commit | 1 | 282,251 | 6.055 s | 0.325 s | 0.435 s | 0.422 s |
| Commit | 4 | 282,251 | 2.692 s | 0.351 s | 0.347 s | 0.355 s |

[Reproduce the measurements](https://ralphbibera.github.io/tla-swift/benchmarks) with the [benchmark runner](scripts/benchmark.mjs).

### Seven more models from TLA+ Examples

Both checkers matched the state counts on all ten models in the tla-ts README. The table shows the median of three runs with `-noGenerateSpecTE`. Other work kept the load average between 8 and 13, so compare the columns of a row rather than single times with other machines. TLA-swift is slower on EWD840, and on MCLamportMutex with four workers. [Run the full comparison](scripts/benchmark-examples.mjs) to check counts and peak resident memory.

| Model | Generated | Distinct | TLA-ts, 1 worker | Swift, 1 worker | TLA-ts, 4 workers | Swift, 4 workers |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| GameOfLife | 131,072 | 65,536 | 0.93 s | 0.64 s | 0.52 s | 0.43 s |
| MCBakery | 3,403,584 | 655,200 | 2.31 s | 1.37 s | 1.55 s | 0.91 s |
| MCLamportMutex | 2,729,079 | 724,274 | 2.50 s | 1.98 s | 0.99 s | 1.19 s |
| MCbtree | 2,820,091 | 374,727 | 2.78 s | 1.72 s | 1.33 s | 0.59 s |
| EWD840 | 4,615,557 | 172,286 | 3.20 s | 3.88 s | 1.73 s | 2.45 s |
| FastPaxos | 320,053 | 25,617 | 1.09 s | 0.94 s | 0.90 s | 0.69 s |
| PaxosCommit | 16,959,159 | 1,321,761 | 9.75 s | 4.78 s | 3.26 s | 2.49 s |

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

See [CONTRIBUTING.md](CONTRIBUTING.md), the [code of conduct](CODE_OF_CONDUCT.md), [SECURITY.md](SECURITY.md) and [AGENTS.md](AGENTS.md). [CHANGELOG.md](CHANGELOG.md) lists the changes in each release.

## License

TLA-swift uses the modified MIT license of tla-ts. You need written permission to sell it, to offer it as a paid or hosted service, or to use it to train or evaluate machine learning models. Those limits mean that it is not an OSI-approved open source license. [LICENSE](LICENSE) has the full terms and the notices for the bundled TLA+ modules.
