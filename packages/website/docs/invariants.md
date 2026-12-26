# Invariants and checks

TLA-swift evaluates an invariant in every state. An invariant must return `true`, and a function that changes state cannot be an invariant.

## An invariant must return true in every state

An invariant is a function that takes no parameters and returns a `Bool`. TLA-swift calls it in every state it reaches. The run fails in the first state where the function returns `false`.

This is the counter from [Check your first file](/quickstart) without its guard. Save it as `counter.swift`:

```swift
var count: Int = 0

func increment() {
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

`small` is the invariant. It reads state and changes nothing. A function that returns a `Bool` and assigns to a state variable, even one it sets back before it returns, could be an action or an invariant. TLA-swift stops at it and says so. Save this as `mut.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
/// @always
func small() -> Bool { count = 0; return true }
```

Running `.build/debug/tla mut.swift` gives:

```text
Error: mut.swift:4:6: function 'small' returns Bool and changes state; use a Void action or an invariant that changes no state
```

The run exits with status 255.

Check the counter with `.build/debug/tla counter.swift`. The run fails. The output from the first `Error:` line is:

```text
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 15, col 14 to line 15, col 41 of module counter>
count = 1

State 3: <increment line 15, col 14 to line 15, col 41 of module counter>
count = 2

State 4: <increment line 15, col 14 to line 15, col 41 of module counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The first line names the invariant. State 4 is the state where it returned `false`. The command exits with status 12.

## The passing run

Put the guard back as the first line of `increment`. Save this as `counter.swift`:

```swift
var count: Int = 0

func increment() {
  if count >= 2 { return }
  count += 1
}

/// @always
func small() -> Bool { return count < 3 }
```

Run the file again with `.build/debug/tla counter.swift`:

```text
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

`small` returned `true` in all 3 states. The command exits with status 0.

## A check must not throw

Not supported yet. TLA-ts calls a function that returns any value other than a boolean in every state and fails if it throws; in TLA-swift every exported function must return `Void` or `Bool`, so any other function is rejected with a file, line and column:

Save this as `Check.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
func sample() -> Int { return count }
```

Running `.build/debug/tla Check.swift` gives:

```text
Error: Check.swift:3:6: exported function 'sample' must return Void or Bool
```

## Errors you throw yourself

Not supported yet. The Swift translator reads a small straight-line subset and rejects `throws` at parse time. Saved as `thr.swift`:

```swift
var count: Int = 0
func increment() throws { if count < 2 { count += 1 } }
```

Running `.build/debug/tla thr.swift` gives:

```text
Error: thr.swift:2:18: expected '{', found 'throws'
```

An action that returns nothing and changes state works today; error handling inside a model does not.

## Write the invariant first

A passing run only says that the invariants you wrote held. It says nothing about a rule you didn't write down. State the rule your code must keep as a function before you trust a pass.

An invariant looks at one state at a time. To state a rule about a step or about the future, read [Temporal properties](/temporal-properties).
