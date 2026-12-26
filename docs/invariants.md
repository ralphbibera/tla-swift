# Invariants

An invariant is a property that must hold in every reachable state. In a Swift source file, a zero-argument function that returns `Bool` is an invariant. The checker evaluates it in the initial state and in every state it reaches. The first state where the function returns `false` fails the run with exit status 12.

## Writing an invariant

```swift
/// @always
func nonNegative() -> Bool { return count >= 0 }
```

The `/// @always` doc comment names the invariant explicitly. A Boolean zero-argument function is also treated as an invariant without the tag; adding the tag makes the intent visible and is checked by the compiler.

An invariant reads state and returns a value. It must return `Bool`; a function returning `Int` or `String` is rejected with a file, line and column. The body of an invariant is a single `return` expression. An assignment inside a Boolean function is rejected with a position, because that function is compiled as an invariant predicate, not as an action.

Invariant names must be valid TLA+ identifiers and must not collide with TLA+ keywords or with each other. Each declared invariant is added to the generated configuration and checked by the model checker.

## What the checker adds

Every Swift model gets one extra invariant named `ModuleTypes` (or `ModuleTypes2` if that name is taken). It checks that each state variable is in its TLA+ domain:

```tla
ModuleTypes == (count \in Int) /\ (flag \in BOOLEAN)
```

A generated model also sets `CHECK_DEADLOCK FALSE`, so a reachable state with no outgoing action is not reported as a deadlock. This matches the model shape where an action that returns early simply does not advance the state.

## What a violation looks like

The output from [Getting started](getting-started.md) shows the shape:

```text
Error: Invariant belowThree is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 8, col 14 to line 8, col 41 of module Counter>
count = 1
...
```

The first line names the invariant that returned `false`. The states below it are the shortest trace the checker found, starting from an initial state. The action label names the function that produced the next state and gives its location in the generated TLA+ module. `Race.swift` in the examples directory fails in the same way; [Reading a failure](reading-a-failure.md) walks through that trace.

The exit status is 12 for an invariant violation and 11 for a deadlock. A passing run prints `Model checking completed. No error has been found.` and exits 0.

## Limits

- Invariants cannot take parameters, because functions in the Swift subset cannot.
- Invariants can only read `Int`, `Bool` and `String` state variables. There are no collection-valued state variables yet.
- Invariants are safety properties. Functions tagged `/// @eventually`, `/// @alwaysEventually` or `/// @eventuallyAlways` are checked as temporal properties instead; see [Temporal properties and fairness](temporal-properties.md).
- For TLA+ modules, invariants come from the `.cfg` file (`INVARIANT` or `INVARIANTS`). See [Checking TLA+ files](checking-tla.md).
