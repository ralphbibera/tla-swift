# Changelog

This file lists the changes in each release. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Before 1.0.0, a minor version can change the API or the output.

## [0.1.0] - 2027-01-01

The first release. TLA-swift checks Swift code against rules that you write in Swift, and checks TLA+ specifications. It is a port of [tla-ts](https://github.com/aidenybai/tla-ts) and runs without a JVM.

### Added

- **Check Swift code.** `tla Checkout.swift CheckoutRules.swift` searches for an order of calls that breaks a rule, and prints the calls that lead there. Your code stays unchanged.
- **Find crashes.** `tla Checkout.swift` needs no rule. It reports an index out of range, an unwrapped `nil`, an overflow, a division by zero or a `fatalError`.
- **Check async code.** It tries overlapping calls of actors, `@MainActor` classes, tasks, task groups and streams.
- **Prove rules.** `tla tlapm` proves `@always` and `@contract` rules for every value, with Z3. It also checks the proofs in a TLA+ module.
- **Check TLA+ files.** `tla Spec.tla` takes TLC's configuration files and options, and prints TLC's output. It matches all 72,885 recorded TLC conformance checks.
- **Compare functions.** `tla same old.swift:clamp new.swift:clamp` finds a difference between two functions, or shows that there is none.
- **Use it with coding agents.** The `tla` skill and [llms.txt](https://ralphbibera.github.io/tla-swift/llms.txt) tell an agent how to write rules, run the checker and report a failure.
- **Use it in CI or as a library.** The repository is a GitHub Action that comments on pull requests, and a Swift package with the `TLA` library.

### Known limits

- Checking Swift code needs a Swift 6 toolchain with `swiftc` on `PATH`.
- There are no builds for Intel Macs or Windows.
- It checks a subset of Swift. It refuses code that it can't check, and a `NOT COVERED` line names what it left out. Combine and library calls that wait, such as `URLSession`, are refused.
- It doesn't find data races between threads.
- Checking a whole package can take minutes and can leave out many functions.
- You can't write a whole specification in Swift yet, as tla-ts allows in TypeScript. Write it in TLA+.

[Limits](https://ralphbibera.github.io/tla-swift/limits) has the full list.

[0.1.0]: https://github.com/ralphbibera/tla-swift/releases/tag/v0.1.0
