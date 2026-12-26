# Check your first file

You write a counter in Swift, run TLA-swift on it, and read the violation it reports. Then you fix the counter and run it again.

## Write the counter

Create `Counter.swift` in an empty folder, and build the command as shown in [Installation](/installation). The file is:

```swift
var count: Int = 0

func increment() {
  count += 1
}

func small() -> Bool { return count < 3 }
```

The file has three parts:

- `var count: Int = 0` is the state. Only a top-level `var` or `let` is state.
- `increment` is an action, which is a function that changes state and returns nothing.
- `small` is an invariant, which is a function with no parameters that returns a `Bool`. It must return `true` in every state.

The claim under test is that `count` stays below 3. Nothing in `increment` enforces that.

## Run it

```shell
.build/debug/tla Counter.swift
```

The run fails:

```text
Starting... (2026-12-26 21:23:38)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:23:38.
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <increment line 15, col 14 to line 15, col 41 of module Counter>
count = 1

State 3: <increment line 15, col 14 to line 15, col 41 of module Counter>
count = 2

State 4: <increment line 15, col 14 to line 15, col 41 of module Counter>
count = 3

4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The command exits with status 12. The times differ on your machine.

## Read the violation

Read the output from the first `Error:` line down:

1. `Invariant small is violated` names the function that returned `false`.
2. `State 1: <Initial predicate>` is the starting state, where `count = 0`.
3. Each later state names the action that produced it. Here that is `increment` three times.
4. `State 4` is the state where `small` returned `false`, with `count = 3`.

This list of states is a trace. It is the sequence of calls that breaks the invariant. The line and column after each action name point into the generated TLA+ module, not into `Counter.swift`. The module is named after the file, here `Counter`.

[Reading a failure](/reading-a-failure) covers every part of this output.

## Fix the counter

Guard the increment so it stops at 2:

```swift
var count: Int = 0

func increment() {
  if count >= 2 { return }
  count += 1
}

func small() -> Bool { return count < 3 }
```

A call that returns without changing state isn't a step. The early `return` says when the action can run.

## Run it again

```shell
.build/debug/tla Counter.swift
```

```text
Starting... (2026-12-26 21:23:38)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:23:38.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

The command exits with status 0. `3 distinct states found` counts the states where `count` is 0, 1 and 2. `0 states left on queue` means the search visited every reachable state. `small` returned `true` in all three.

## Next step

The words state, action, invariant and trace each have a precise meaning. [Concepts](/concepts) defines them with this same counter, and adds what Swift supports besides guards.
