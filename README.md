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

## What it can check

- **Works well:** code with clear rules and a small state, such as a checkout, a cache, a list, layout math or an actor. It also finds crashes without any rule.
- **Partly:** whole packages. A check can take minutes and can leave out many functions. A `NOT COVERED` line names what it left out.
- **Not yet:** Combine, library calls that wait, such as `URLSession`, and data races between threads.

A pass covers only the calls and values that it tried, which the output lists. [Limits](https://ralphbibera.github.io/tla-swift/limits) has the details.

## Benchmarks

TLA-swift gets the same state counts as TLA-ts on all ten models in the TLA-ts README. Of the 20 timings below, it is faster in 15, equal in 1 and slower in 4. Bold marks the faster one.

| Model | Distinct states | TLA-ts, 1 worker | TLA-swift, 1 worker | TLA-ts, 4 workers | TLA-swift, 4 workers |
| --- | ---: | ---: | ---: | ---: | ---: |
| Queue | 44,044 | 0.29 s | **0.05 s** | 0.25 s | **0.04 s** |
| Philosophers | 128,889 | 0.33 s | **0.18 s** | 0.30 s | **0.13 s** |
| Commit | 282,251 | **0.45 s** | 0.57 s | 0.34 s | 0.34 s |
| GameOfLife | 65,536 | 0.93 s | **0.64 s** | 0.52 s | **0.43 s** |
| MCBakery | 655,200 | 2.31 s | **1.37 s** | 1.55 s | **0.91 s** |
| MCLamportMutex | 724,274 | 2.50 s | **1.98 s** | **0.99 s** | 1.19 s |
| MCbtree | 374,727 | 2.78 s | **1.72 s** | 1.33 s | **0.59 s** |
| EWD840 | 172,286 | **3.20 s** | 3.88 s | **1.73 s** | 2.45 s |
| FastPaxos | 25,617 | 1.09 s | **0.94 s** | 0.90 s | **0.69 s** |
| PaxosCommit | 1,321,761 | 9.75 s | **4.78 s** | 3.26 s | **2.49 s** |

It is also faster than TLC, the original checker in Java, on the three models that we timed with both:

| Model | TLC, 1 worker | TLA-swift, 1 worker | TLC, 4 workers | TLA-swift, 4 workers |
| --- | ---: | ---: | ---: | ---: |
| Queue | 0.603 s | **0.034 s** | 0.659 s | **0.035 s** |
| Philosophers | 1.437 s | **0.161 s** | 0.838 s | **0.129 s** |
| Commit | 6.055 s | **0.435 s** | 2.692 s | **0.347 s** |

- These times are for TLA+ files. Checking Swift code also takes time to compile and translate it, which they leave out.
- Each time is the median of three runs on an Apple M4, including startup, with `-noGenerateSpecTE`. The two tables come from separate runs.
- Other work was running on the Mac, so compare times within a row and treat small differences as noise.

[Benchmarks](https://ralphbibera.github.io/tla-swift/benchmarks) has the memory use, the exact setup and the commands to run them yourself.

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
