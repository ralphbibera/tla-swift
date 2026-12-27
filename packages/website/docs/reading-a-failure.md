# Reading a failure

This page reads the output of a failing run on a Swift file from top to bottom. It covers which rule broke, the calls that led there, and the state after each call.

## A model that oversells

This model reserves stock for an order and ships it later:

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

Save it as `Oversell.swift` and run it:

```shell
.build/debug/tla Oversell.swift
```

```text
Parsing file /Oversell.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Parsing file SequencesExt.tla
Parsing file FiniteSetsExt.tla
Parsing file Folds.tla
Parsing file Functions.tla
Parsing file Bags.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Folds
Semantic processing of module Functions
Semantic processing of module FiniteSetsExt
Semantic processing of module Bags
Semantic processing of module SequencesExt
Semantic processing of module Oversell
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module Oversell
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant stockIsNotNegative is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ stock = 2
/\ reserved = 0

State 2: <reserve line 16, col 12 to line 16, col 77 of module Oversell>
/\ stock = 2
/\ reserved = 1

State 3: <reserve line 16, col 12 to line 16, col 77 of module Oversell>
/\ stock = 2
/\ reserved = 2

State 4: <reserve line 16, col 12 to line 16, col 77 of module Oversell>
/\ stock = 2
/\ reserved = 3

State 5: <ship line 18, col 9 to line 18, col 79 of module Oversell>
/\ stock = 1
/\ reserved = 2

State 6: <ship line 18, col 9 to line 18, col 79 of module Oversell>
/\ stock = 0
/\ reserved = 1

State 7: <ship line 18, col 9 to line 18, col 79 of module Oversell>
/\ stock = -1
/\ reserved = 0

16 states generated, 12 distinct states found, 1 states left on queue.
The depth of the complete state graph search is 7.
Finished in 00s at <time>
```

The command exits with status 12.

## The header

The lines before the first `Error:` describe the run. The output keeps the format of TLC, the TLA+ model checker that TLA-swift reimplements. The times differ on each run.

`Finished computing initial states: 1 distinct state` counts the starting states. A state variable without an initial value starts at every value of its type and gives more than one.

## Which rule broke

The first `Error:` line names the function that failed. Its wording tells you the kind of rule:

| First error line | Meaning |
| --- | --- |
| `Invariant stockIsNotNegative is violated.` | The invariant returned `false` in the last state |
| `Temporal property finishes was violated.` | An `@eventually`, `@alwaysEventually`, `@eventuallyAlways` or `@leadsTo` property failed |
| `Deadlock reached.` | No action can run in the last state. Reported for a `.tla` module by default and for Swift with `-checkDeadlock` |

## The trace

A trace is the list of states from the start to the failure. Read it as a list of calls:

1. `State 1: <Initial predicate>` is the starting state.
2. Each later state starts with the action that produced it. `<reserve ...>` means a call to `reserve`.
3. The lines under it are the values of every state variable after that call.

An action with parameters shows its arguments, such as `<increment(2) ...>`.

Here the trace is three calls to `reserve` and three calls to `ship`. The `reserve` guard caps how many reservations exist but ignores that `stock` is only 2. Three reservations fit, then three shipments take `stock` from 2 to -1.

The line and column after the action name point into the generated TLA+ module, not your file. The module is named after the source file. Use the action name and the arguments.

## How values print

State values print in TLA+ notation:

- `true` and `false` print as `TRUE` and `FALSE`.
- A string such as `"up"` prints as `"up"`.
- An `Int` prints as a decimal integer.
- An optional value with no value prints as `Null`.

A model with more than one variable prints each on its own line after `/\`, in alphabetical order.

## Traces that don't end

A temporal property fails on a run that goes on forever, so its trace has one of two endings:

- `State 3: Stuttering` means the run stays in the previous state forever.
- `Back to state 1: <flap ...>` means that call returns to state 1, and the run loops.

[Temporal properties](/temporal-properties) has a model for each.

## The footer

`16 states generated, 12 distinct states found, 1 states left on queue` counts the search up to the failure. States left on the queue mean the search stopped before it visited everything.

## Fix it and run again

Change the guard in `reserve` to count what is already reserved. Save this as `Oversell2.swift`:

```swift
var stock: Int = 2
var reserved: Int = 0

func reserve() {
  if reserved >= stock { return }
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

The run with `.build/debug/tla Oversell2.swift` passes with 6 distinct states and exits with status 0:

```text
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 3.3E-19
7 states generated, 6 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 5.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 2 and the 95th percentile is 2).
```

To find out why a passing run can still miss a bug, read [Limits](/limits).
