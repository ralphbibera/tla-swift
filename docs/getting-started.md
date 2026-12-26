# Getting started

This page builds the package from source, checks a Swift file, reads the failure, and fixes the file. It assumes a Swift 6 toolchain is installed. The commands below use `.build/debug/tla`; run them from the repository root after `swift build -j 2`.

## Build

```sh
swift build -j 2
.build/debug/tla --help
```

The `--help` output lists the options the command accepts:

```text
Usage: tla file.tla|file.swift [-config file.cfg] [-seed n] [-tool] [-deadlock] [-continue]
    [-nowarning] [-dfid depth]
  -config     Use this configuration instead of the module's sibling .cfg file
  -seed       Use this seed for the Randomization and RandomElement operators
  -tool       Emit TLC tool messages
  -deadlock   Disable deadlock checking
  -continue   Continue after a violation
  -nowarning  Suppress warnings
  -dfid       Check depth first with the given maximum depth

A .swift file is compiled to TLA+ and checked in memory. Swift source errors are
reported with file, line and column.
```

## Write a counter that fails

Create `Counter.swift`:

```swift
var count: Int = 0

func increment() {
  count += 1
}

/// @always
func belowThree() -> Bool { return count < 3 }
```

The top-level `var` is state. `increment` is an action because it assigns to state and returns nothing. `belowThree` is an invariant because it takes no arguments and returns `Bool`; the `/// @always` doc comment marks it as one explicitly.

Check the file:

```sh
.build/debug/tla Counter.swift
```

```text
Starting... (2026-12-26 20:53:27)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:53:27.
Error: Invariant belowThree is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 8, col 14 to line 8, col 41 of module Counter>
count = 1

State 3: <increment line 8, col 14 to line 8, col 41 of module Counter>
count = 2

State 4: <increment line 8, col 14 to line 8, col 41 of module Counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The command exits with status 12. The checker tried every action from every reachable state. After three calls to `increment`, `count` is 3 and the invariant returns `false`.

## Fix the counter

Either strengthen the invariant or guard the action. Add a guard at the start of `increment` and relax the invariant to match:

```swift
var count: Int = 0

func increment() {
  if count >= 3 { return }
  count += 1
}

/// @always
func atMostThree() -> Bool { return count <= 3 }
```

Check it again:

```sh
.build/debug/tla Counter.swift
```

```text
Starting... (2026-12-26 20:58:20)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:58:20.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

The command exits with status 0. A call to `increment` at `count = 3` returns early without changing state, so it is not a step and cannot reach `count = 4`. The guard is what bounds the state space.

## Next

- [State and actions](state-and-actions.md) explains what the Swift source subset supports.
- [Invariants](invariants.md) shows how invariants are recognized and checked.
- [Reading a failure](reading-a-failure.md) walks through a longer trace.
- [Checking TLA+ files](checking-tla.md) checks a `.tla` module and its `.cfg` file.
