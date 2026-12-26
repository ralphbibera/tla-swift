# tla-swift

A Swift port of [tla-ts](https://github.com/aidenybai/tla-ts) by Aiden Bai. It provides:

- a `tla` command that model checks TLA+ specifications and a small Swift source subset;
- a `TLA` library target with the same checker.

The model checker is written in Swift and does not need Java or the JVM. A `.tla` file is checked the way TLC checks it, and a `.swift` file is translated to TLA+ in memory before it is checked. The port is in progress and does not yet match tla-ts or TLC in every case. See [Limits](packages/website/docs/limits.md) before relying on a result.

## Quick example

`examples/swift-source/Counter.swift` defines a bounded counter with two invariants:

```swift
var count: Int = 0

/// @always
func nonNegative() -> Bool { return count >= 0 }

/// @always
func atMostThree() -> Bool { return count <= 3 }

func increment() {
  if count >= 3 { return }
  count += 1
}

func decrement() {
  if count <= 0 { return }
  count -= 1
}
```

Build the package and check the file:

```sh
swift build -j 2
.build/debug/tla examples/swift-source/Counter.swift
```

```text
Starting... (2026-12-26 20:51:49)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:51:49.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 6.5E-19
7 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

`examples/swift-source/Race.swift` fails its invariant, exits with status 12, and prints the trace that reaches the failure. [Reading a failure](packages/website/docs/reading-a-failure.md) walks through that output.

## Build and run from source

You need a Swift 6 toolchain. The package uses `swift-tools-version: 6.0`, declares macOS 13 or later, and was built and tested here with Swift 6.0.3 on Ubuntu 24.04. There are no Swift package dependencies; the build links the system zlib library (`zlib1g-dev` on Debian or Ubuntu).

```sh
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -j 2
.build/debug/tla examples/swift-source/Counter.swift
swift test
```

On a machine with one CPU and little memory, `-j 1` is a safer build flag. The command is `.build/debug/tla` for a debug build; use `swift build -c release` and `.build/release/tla` for a release build.

Check a TLA+ module by passing the `.tla` file; a sibling `.cfg` file with the same name is used automatically:

```sh
.build/debug/tla Lamp.tla
```

The package also exposes the `TLA` library product, which contains `ModelChecker`, `SwiftSourceCompiler` and the contract types. `swift test` runs the XCTest suite, including the Swift source compiler tests.

## Documentation

- [Getting started](packages/website/docs/quickstart.md)
- [State and actions](packages/website/docs/state-and-actions.md)
- [Invariants](packages/website/docs/invariants.md)
- [Temporal properties and fairness](packages/website/docs/temporal-properties.md)
- [Reading a failure](packages/website/docs/reading-a-failure.md)
- [CLI reference](packages/website/docs/cli.md)
- [Checking TLA+ files](packages/website/docs/checking-tla.md)
- [Limits](packages/website/docs/limits.md)

## Current limits

These are the main gaps today; [Limits](packages/website/docs/limits.md) has the details.

- Swift source support is a small subset. Functions cannot take parameters, state variables are limited to `Int`, `Bool` and `String`, and collections, division and loops are rejected. Temporal properties and fairness are supported with doc tags (`@eventually`, `@alwaysEventually`, `@eventuallyAlways`, `@fair`, `@strongFair`); see [Temporal properties](packages/website/docs/temporal-properties.md).
- Swift state variables are not bounded automatically. A model with an unguarded counter has an infinite state space and will not finish.
- TLA+ checking covers much of the language and the bundled standard modules, but not all of it. Some recorded TLC behavior still differs or is unsupported.
- The `tla` command implements only the options listed in [the CLI reference](packages/website/docs/cli.md).
- There is no source map from the generated TLA+ module back to Swift lines, so trace locations for `.swift` files refer to the generated module.

## License

This is a Swift port of [tla-ts](https://github.com/aidenybai/tla-ts) by Aiden Bai. The project is under the modified MIT license in [LICENSE](LICENSE), which also contains the third-party notices for the bundled TLA+ modules.
