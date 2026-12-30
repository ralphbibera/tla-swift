---
name: tla
description: Use tla-swift to model-check or prove Swift code and TLA+ specs. Use to verify invariants, find race conditions or actor reentrancy bugs, check liveness failures, compare functions, or explain a counterexample.
---

# TLA

Use `tla-swift` to verify app behavior with TLA+, without the JVM. Read the implementation, check the code directly or model the relevant behavior, run `tla`, and explain each violation with its counterexample.

## Install

If `tla` is not on `PATH`, install the verified release binary (macOS arm64, Linux x86_64, Linux arm64):

```sh
curl -fsSL https://ralphbibera.github.io/tla-swift/install.sh | sh
```

Or download an archive from [GitHub Releases](https://github.com/ralphbibera/tla-swift/releases), or build from source:

```sh
git clone https://github.com/ralphbibera/tla-swift
cd tla-swift
swift build -c release
```

## Model the app

1. Read the code and tests behind the behavior you are checking. Identify state, actions, initial conditions, and expected properties. Follow calls across files when they affect the model.
2. Check one `.swift` file, a directory (`tla Sources/MyCore`, skipping hidden files and folders), or compile several together (`tla Model.tla.swift Helper.swift` or a quoted glob `"models/*.swift"`). When any input is named `[name].tla.swift`, the first such file is the model and supplies the TLA+ module name; the other files are helpers callable without Swift `import` statements. State variables live in top-level `var` or `let` declarations, or inside `final class` / `actor` instances held at top level.
3. Choose finite bounds for actors, requests, queues, retries, and values. By default, for action parameters and uninitialized state variables, signed ints (`Int`, `Int8`–`Int64`) take `-3..3`, unsigned ints (`UInt`, `UInt8`–`UInt64`) take `0..3`, `Bool` takes `true`/`false`, `String` takes the string literals in the file (or `""`, `"a"`, `"b"` when none appear), and arrays/sets/dictionaries hold up to 3 items. Override per function or per parameter with `/// @range(lo...hi)` / `/// @range(lo..<hi)`, `/// @values(...)`, and `/// @maxLength(n)` (composable with property/fairness tags). Initialized state variables are not restricted to `-3..3`; actions can compute any `Int32` value. State what the model leaves out.
4. Encode properties and state-space rules with `///` doc tags:
   - `/// @always`: invariant checked in every state, or action property taking one `before:` tuple/struct parameter naming the previous state
   - `/// @eventually`, `/// @alwaysEventually`, `/// @eventuallyAlways`, `/// @leadsTo other`: temporal liveness properties
   - `/// @fair`, `/// @strongFair`: weak or strong fairness on an action (only when the system guarantees it)
   - `/// @constraint`: prune states where the function returns `false`
   - `/// @actionConstraint`: prune transitions where the function returns `false`
   - `/// @view`: project concrete state to abstract state for visited-state deduplication
   - `/// @symmetric`: mark an `enum` whose cases are interchangeable
   - `/// @refines path [Spec]`: check refinement against an abstract `.tla` contract
   - `/// @range(lo...hi)`, `/// @range(lo..<hi)`, `/// @values(...)`, `/// @maxLength(n)`: override parameter bounds (composable with property and fairness tags)

An action is an atomic step in the model; inside an `async` function, code between `await` points is atomic and each `await` lets another call interleave (including actor reentrancy). Keep early `return` or `guard ... else { return }` checks at the top of synchronous actions. For example:

```swift
var stock: Int = 2
var reserved: Int = 0

func reserve() {
  if reserved == 3 { return }
  reserved += 1
}

func ship() {
  if reserved == 0 { return }
  reserved -= 1
  stock -= 1
}

/// @always
func stockIsNotNegative() -> Bool { return stock >= 0 }
```

### Supported Swift features

- Types and declarations: `Int`, `Int8`–`Int64`, `UInt`, `UInt8`–`UInt64`, `Bool`, `String`, arrays `[T]`, sets `Set<T>`, dictionaries `[K: V]`, tuples `(A, B)` (labeled or unlabeled), optionals `T?`, structs, enums (including associated values and `CaseIterable.allCases`), `final class`, `actor`, generics with constraints, protocols and default methods in extensions, `typealias`, computed properties, `static` members, nested types.
- Control flow and expressions: helper function calls, `inout` parameters, default parameter values, early returns and `guard`, `if`/`else`, `if let`, `guard let`, `switch`, `if case let`, `guard case let`, mutable local `var` and local `let`, ternary `?:`, `for` loops (constant bounds unrolled; runtime ranges, `stride`, `for x in` over arrays/sets/dictionaries, `enumerated()`, `indices`, `reversed()`, `where` loops), arithmetic `+`, `-`, `*`, truncating `/` and `%`, `quotientAndRemainder(dividingBy:)`, comparisons, `&&`, `||`, `!`, string interpolation (scalar/unit-enum values), and `async`/`await`.
- Standard library helpers: `Array` slicing (`prefix`, `suffix`, `dropFirst`, `dropLast`), `Set` mutating methods (`formUnion`, `formIntersection`, `subtract`, `formSymmetricDifference`, `update(with:)`), `Dictionary` (`updateValue`, `removeValue`, `mapValues`), and `Optional` (`map`, `flatMap`).
- Closures: non-escaping closures passed inline to `map`, `filter`, `reduce`, `contains(where:)`, `allSatisfy`, `first(where:)`, `firstIndex(where:)`, `count(where:)`, `min(by:)`, `max(by:)`, `sorted(by:)`, `forEach`, and function-typed helper parameters.
- Invariants may take parameters (quantified over the type's finite bounds).

### Current limits to respect

- Unsupported or refused: Swift `import` modules, `deinit`, escaping closures, string indexing/slicing, and `Array` slice replacement. Action parameters whose type cannot be enumerated (such as `Double`) cause that action to be skipped (exit `0` if other actions remain, `75` if all are skipped).
- Bounds: `Int` parameters and uninitialized vars use `-3..3`; `Int32` overflow fails the check instead of wrapping; arrays hold up to 3 items in parameter/uninitialized domains; each class holds at most 3 reachable instances per state (unreachable instances are dropped and ids renumbered); `async` checks at most 2 concurrent calls per function; loops that skip `await` have a 10,000-turn limit; exported classes without a top-level instance are capped at 1,000 distinct states.
- `tla tlapm File.swift` treats `Int` as unbounded (so it does not prove absence of `Int` overflow) and requires LS4 (from TLAPS) in addition to an SMT solver such as Z3 for its generated `PTL` obligations. `tla tlapm` rejects `while` loops and temporal-tagged functions on Swift files.
- `tla` takes single-dash TLC options (`-help`/`-h`, not `--help`/`--version`).

## Read the docs

The rules for what `tla-swift` checks change between versions, so read them from the docs before writing or running a model.

1. Fetch `https://ralphbibera.github.io/tla-swift/llms.txt`. It links every page of the docs as Markdown.
2. Read the pages for the work in front of you:
   - [State and actions](https://ralphbibera.github.io/tla-swift/state-and-actions.md): state, actions, structs, enums, generics, protocols, closures, loops
   - [Invariants and checks](https://ralphbibera.github.io/tla-swift/invariants.md): invariants checked in every state
   - [Types and bounds](https://ralphbibera.github.io/tla-swift/types-and-bounds.md): finite domains, class bounds, standard library support
   - [Temporal properties](https://ralphbibera.github.io/tla-swift/temporal-properties.md): `@always`, `@eventually`, `@fair`, `@strongFair`, `@constraint`, `@actionConstraint`, `@view`, `@symmetric`, `@refines`
   - [Separate models](https://ralphbibera.github.io/tla-swift/separate-models.md): multi-file `[name].tla.swift`, classes, shared instances, weak references, exported classes
   - [Proving](https://ralphbibera.github.io/tla-swift/proving.md): `tla tlapm` on `.tla` and `.swift` files and backend requirements
   - [Reading a failure](https://ralphbibera.github.io/tla-swift/reading-a-failure.md): reading counterexample traces
   - [Limits](https://ralphbibera.github.io/tla-swift/limits.md): what a passing run does not cover
   - [CLI reference](https://ralphbibera.github.io/tla-swift/cli.md): `tla`, `tla translate`, `tla same`, `tla tlapm`, options, and exit statuses
   - [Checking TLA+ files](https://ralphbibera.github.io/tla-swift/checking-tla.md): `.tla` and `.cfg` files
3. If the docs and the installed binary disagree, trust `tla -help` and the checker's own output.

Honest-use rules:

- Never weaken an invariant or add a guard to make a run pass. Change a property only when the requirements justify it.
- Add `@fair` or `@strongFair` only when the implementation or its environment gives that scheduling guarantee.
- Keep reachable state inside the bounds. A guard that stops the model before a bug hides the bug.
- Remember that `@symmetric` is trusted as declared; never tag an enum whose members are distinguished by code.

## Run and investigate

Run the command that matches the task:

```sh
tla Counter.swift
tla Model.tla.swift Helper.swift
tla Checkout.tla -config Checkout.cfg
tla translate Counter.swift
tla same a.swift:old b.swift:new
tla tlapm Module.tla
tla tlapm Ledger.swift
```

Keep the checker output and exit status (`0` pass, `1` usage error, `10` assume/postcondition, `11` deadlock, `12` invariant/safety violation, `13` liveness/action property violation, `14` assert, `75` spec evaluation failure or `tla same` refusal, `150`/`151` module/config read error, `255` Swift source error). A Swift compile error, a `ModuleTypes` failure, or an unfinished search is not a passing result.

A failing invariant prints a trace, for example:

```text
Error: Invariant stockIsNotNegative is violated.
```

followed by the states from `<Initial predicate>` to the violation. Read the complete counterexample and map its actions and values back to the app's code. For a liveness failure, explain the repeating cycle or stuttering that prevents progress. Distinguish an implementation defect from an inaccurate model or an unsupported assumption.

If fixing the app is in scope, add a regression test for the counterexample, fix its cause, and rerun the model and relevant tests. Correct a model only when the implementation or requirements justify the change. Preserve the failing property.

Report the checked files, properties, bounds, assumptions, and completed search statistics. Include the command and numbered steps for each violation. A passing result applies to the explored model and its bounds. Identify modeled behavior separately from code checked directly.
