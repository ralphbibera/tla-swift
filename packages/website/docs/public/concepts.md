# Concepts

This page defines the terms the rest of the docs use: state, action, invariant, check, trace, state space, bounded types, deadlock, safety and liveness. One counter runs through every section.

## State and actions

A state is one assignment of values to the file's top-level `var` and `let` variables. An action is a function that changes state.

Save this as `counter.swift`:

```swift
var count: Int = 0

func increment() {
  if count >= 2 { return }
  count += 1
}

func small() -> Bool { return count < 3 }
```

This file has one state variable, `count`, and one action, `increment`. TLA-swift calls each action from every state it reaches. A call that returns without changing state isn't a step, so the early `return` says when `increment` can run.

## Bounded types

TLA-swift calls an action with every value of its parameters' types. `toAlice: Bool` has two values, so TLA-swift tries `transfer(true)` and `transfer(false)` from each state.

Each type has a fixed, finite set of values. A `Bool` has two. An `Int` takes the integers from -3 to 3. That bound is what makes the search finite. [Types and bounds](/types-and-bounds) has the full table.

## Invariants and traces

An invariant is a function with no parameters that returns a `Bool`. It must return `true` in every reachable state. `small` is the invariant here.

A trace is the sequence of states from the start to a violation. Run `.build/debug/tla counter.swift` on the file above:

```text
Starting... (2026-12-26 21:25:03)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:25:03.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

This version passes. Add an unguarded step to see a trace: change `increment` to `count += 1` without the guard and the run fails after three calls, with `count = 3` in the last state. The trace lists the states that reach the failure.

## State space

The state space is the set of states reachable from the start by any sequence of actions. The passing run from `.build/debug/tla counter.swift` reports it:

```text
3 states generated, 3 distinct states found, 0 states left on queue.
```

The three distinct states are `count = 0`, `count = 1` and `count = 2`. TLA-swift tested `small` in each distinct state.

## Checks

A check is an exported function that returns a value other than `Bool`. TLA-swift calls it with every value of its parameters' types in every reachable state. A trap in a check, such as an array index out of range or division by zero, fails the run with the trace that reached it.

Save this as `Check.swift`:

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
func sample() -> Int { return count }
```

Running `.build/debug/tla Check.swift` passes with 3 distinct states:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

A check that reads past the end of an array fails with exit status 12 and the trace to the state that trapped.

## Deadlock

A deadlock is a state where no action can run. In the fixed counter, `count = 2` is a deadlock, because the call to `increment` returns early.

TLA-swift doesn't report deadlock for a Swift file by default: generated configurations set `CHECK_DEADLOCK FALSE`, so the fixed counter passes. Pass `-checkDeadlock` to make a deadlock fail the run. A TLA+ module reports deadlock by default; see [Checking TLA+ files](/checking-tla).

## Safety and liveness

An invariant is a safety property. It says a bad state is never reached, and a finite trace is enough to show a violation.

A liveness property says something does happen. Add one to the counter with the `@eventually` tag:

Save this as `ReachesTwo.swift`:

```swift
var count: Int = 0

func increment() {
  if count >= 2 { return }
  count += 1
}

/// @eventually
func reachesTwo() -> Bool { return count == 2 }
```

Running `.build/debug/tla ReachesTwo.swift` fails with status 13. This excerpt starts at the first `Error:` line:

```text
Error: Temporal property reachesTwo was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
count = 0

State 2: <increment line 65, col 14 to line 65, col 52 of module ReachesTwo>
count = 1

State 3: Stuttering
```

`Stuttering` means the run stays in `count = 1` forever. Nothing in the file says `increment` must be called again. Fairness is that requirement. The `@fair` tag makes TLA-swift ignore runs that could call the action forever but never do:

```swift
/// @fair
func increment() {
  if count >= 2 { return }
  count += 1
}
```

With `@fair` on `increment`, the run passes with status 0.

## Next step

[State and actions](/state-and-actions) covers what a top-level `var` or `let` can hold, including the scalar types the translator accepts today.
