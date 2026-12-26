# Limits

This project is a Swift port of [tla-ts](https://github.com/aidenybai/tla-ts) in progress. It implements a real model checker and a real Swift-to-TLA translator, but it does not match tla-ts or TLC in every feature yet. This page lists what the current `main` branch does not do, so a passing or failing run is read with the right expectations.

A passing run only says that the invariants you listed held in the states the checker reached, inside the model you described. It is not a proof that the Swift program or the TLA+ specification is correct, and it does not replace tests or review.

## Swift source limits

The translator accepts a deliberately small subset of Swift. See [State and actions](state-and-actions.md) for the supported syntax.

- **No function parameters.** `func increment(by: Int)` is rejected with `function parameters are not supported`. There are no parameterized actions or parameterized invariants.
- **No function calls.** An action cannot call another Swift function. Calling `bump()` fails with `unsupported statement starting with 'bump'`. Helper functions are not compiled.
- **Only scalar state.** A state variable must be `Int`, `Bool` or `String` with a constant initial value. Arrays, dictionaries, tuples, optionals, enums and structs are not accepted, and associated state such as `balances = [alice: 2, bob: 2]` from tla-ts models is not supported yet.
- **No division or remainder.** `/` and `%` are rejected because Swift integer division has different rounding behavior from TLA+ `\div`.
- **No loops or switch.** The body supports assignments, local `let`, `if`/`else`, the ternary operator and early-return guards.
- **Limited control flow.** `return` is only supported as a leading guard: `guard condition else { return }` or an early `if condition { return }` before any other statement. Guards after another statement are rejected.
- **Immutable state.** A top-level `let` is state but cannot be assigned. Only `var` variables can be updated, and local bindings cannot shadow a state variable.
- **Temporal properties depend on the liveness checker.** `@eventually`, `@alwaysEventually`, `@eventuallyAlways` and fairness tags `@fair` and `@strongFair` work in Swift files (see [Temporal properties](temporal-properties.md)), but they run through the same partial liveness checker described below. A function can carry only one property tag, and fairness tags apply only to actions.
- **State variables are unbounded.** `Int` is checked against all TLA+ integers, `Bool` against all booleans, and `String` against all strings. The translator does not assign small finite ranges the way tla-ts does for TypeScript types. A model stays finite only because its guards bound it. For example, `func increment() { count += 1 }` with no guard never finishes. Add a guard such as `if count >= 3 { return }`.
- **Deadlock checking is off for Swift models.** Generated configurations set `CHECK_DEADLOCK FALSE`, so a reachable state with no outgoing action is not reported.
- **No source map.** Trace action labels for a Swift file give line and column numbers in the generated TLA+ module, not in the `.swift` source. Swift compile errors do report the `.swift` file, line and column.
- **One runtime model.** All zero-argument non-Boolean functions are actions and all zero-argument Boolean functions are invariants. There is no separate model file or annotation to choose which functions are checked.

## TLA+ checker limits

- **Not complete TLC parity.** The conformance runner compares output against recorded TLC transcripts, and some recorded cases still differ or fail. TLA+ features that are untested in this repository should be treated as unverified, even when they parse.
- **Liveness is partial.** `PROPERTY` entries, temporal formulas and Swift temporal doc tags have a dedicated checker, but coverage is narrower than TLC's and some combinations with constraints or symmetry are only warnings or unsupported. Depth-first checking with `-dfid` does not support liveness properties.
- **The CLI surface is partial.** The parser accepts many TLC option spellings for compatibility, but several are validated and then ignored. Only the options listed in [CLI reference](cli.md) are known to change checking behavior. Multi-worker checking, checkpointing, disk-backed state queues and JSON output are not implemented; the checker always runs in one process.
- **Single process, in-memory state set.** The checker runs one breadth-first or depth-first search in one process and keeps visited states in memory. Large state spaces can run out of memory; there is no disk-backed state queue or parallel worker pool.
- **Looking up modules.** The root module and sibling `.tla` files are read from the module's directory. Other extended modules come from the bundled set listed in [Checking TLA+ files](checking-tla.md), or fail as missing modules. There is no module search path option in the `tla` command.
- **Configuration coverage.** The configuration reader recognizes the keywords listed in [Checking TLA+ files](checking-tla.md), but not every keyword combination is covered by tests. `SYMMETRY`, `VIEW`, `ALIAS`, constant tables and overrides are implemented to varying degrees; verify a model before depending on them.
- **Proof checking is experimental.** A `tla tlapm` front end exists in the source tree and has unit tests, but it is not part of the workflow documented in these pages and needs external provers for real proofs. It is not at parity with tla-ts proving.

## Reproducing and contributing

The repository also contains a `conformance` executable used to replay recorded TLC output from tla-ts. That harness and its fixtures are for development; the examples in these docs were written and run by hand against `main` with `.build/debug/tla`. See the example sources under `examples/swift-source` for complete working inputs.
