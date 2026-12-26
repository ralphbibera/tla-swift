# State and actions

A `.swift` file passed to `tla` is translated to a TLA+ module and checked in memory. This page describes the Swift subset the translator accepts today and how its pieces map to a model.

## A top-level variable is state

Each top-level `var` or `let` is a state variable. Its initial value must be a constant literal of one of three types:

| Swift type | Initial example | TLA+ domain check |
| --- | --- | --- |
| `Int` | `var count: Int = 0` | `count \in Int` |
| `Bool` | `var open: Bool = false` | `open \in BOOLEAN` |
| `String` | `var mode: String = "idle"` | `mode \in STRING` |

The type may be written or inferred from the initial value. A declared type that does not match the initial value is rejected with a file, line and column. A top-level `let` is state that cannot be assigned. Only `var` variables may be assigned inside actions.

Declaring a single initial value gives one initial state. Every state variable is part of the state, and the checker prints all of them in a trace.

The domains `Int`, `BOOLEAN` and `STRING` are not bounded ranges. A model is finite only when its guards keep the values finite. The counter in [Getting started](getting-started.md) is bounded by `if count >= 3 { return }`. A counter without a guard keeps producing new values and the run does not finish.

## An action is a function that changes state

A zero-argument function that returns nothing is an action. The checker executes every action from every reachable state. Each execution that changes a variable produces a successor state, and the checker explores that state in turn.

Save this as `Guard.swift`:

```swift
var count: Int = 0

func increment() {
  guard count < 2 else { return }
  count += 1
}
```

```sh
.build/debug/tla Guard.swift
```

```text
Starting... (2026-12-26 20:59:23)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:59:23.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

### Guards

An action can be restricted with a guard. Two forms are accepted, and both must come before any other statement in the function:

```swift
guard count < 2 else { return }
```

```swift
if count >= 2 { return }
```

The condition is conjoined with the action in the generated TLA+ module. When it is false, the action does not change state. Assignments in a branch after the guard are applied only when the action runs.

### Statements and expressions

The translator supports:

- assignments with `=`, `+=`, `-=` and `*=`;
- local `let` bindings inside a function;
- `if` and `else` blocks, with values merged by condition when branches assign different values;
- the ternary operator `condition ? a : b`;
- integer, Boolean and string literals, state variables, local variables and parentheses;
- `+`, `-`, `*`;
- `==`, `!=`, `<`, `<=`, `>`, `>=`;
- `&&`, `||`, `!`.

Types are checked before the module is generated. For example, assigning a `Bool` to an `Int` variable, or using `&&` with an integer, is reported with the file, line and column. Division and remainder are rejected because Swift's integer division differs from TLA+'s `\div`.

### Branching example

Save this as `Walk.swift`:

```swift
var x: Int = 0
var step: Int = 1

func advance() {
  if x > 2 { return }
  let next = x + step
  if next > 2 {
    x = 0
  } else {
    x = next
  }
}

func flip() {
  step = 3 - step
}
```

```sh
.build/debug/tla Walk.swift
```

```text
Starting... (2026-12-26 20:57:57)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:57:57.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 2.3E-18
13 states generated, 6 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 2 and the 95th percentile is 2).
```

Both functions are actions. `advance` is guarded by `if x > 2 { return }`, and `flip` moves `step` between 1 and 2, which keeps the model finite.

## What is rejected

The translator reports Swift source errors as `path:line:column: message` and exits with status 255. Supported limits today include:

- function parameters are not supported, for example `func increment(by: Int)` is rejected;
- function calls are not translated; only the actions and invariant predicates in the file are checked;
- arrays, dictionaries, tuples, optionals, enums and structs are not state types;
- loops, `switch`, `return` in the middle of an action, division and remainder are not supported;
- a local binding may not shadow a state variable;
- a function can carry only one property doc tag, and fairness tags `@fair` and `@strongFair` apply only to actions. Temporal properties are described in [Temporal properties and fairness](temporal-properties.md).

See [Limits](limits.md) for the full list and for the TLA+ side of the checker.
