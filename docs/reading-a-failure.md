# Reading a failure

This page reads a failing run from top to bottom. The input is `examples/swift-source/Race.swift` from the repository:

```swift
var value: Int = 0
var leftRead: Int = 0
var rightRead: Int = 0
var leftPending: Bool = false
var rightPending: Bool = false
var leftBegan: Bool = false
var rightBegan: Bool = false
var writes: Int = 0

/// @always
func writesReflectValue() -> Bool {
  return writes != 2 || value == 2
}

func beginLeft() {
  if leftBegan { return }
  leftBegan = true
  leftRead = value
  leftPending = true
}

func beginRight() {
  if rightBegan { return }
  rightBegan = true
  rightRead = value
  rightPending = true
}

func commitLeft() {
  if !leftPending { return }
  value = leftRead + 1
  leftPending = false
  writes += 1
}

func commitRight() {
  if !rightPending { return }
  value = rightRead + 1
  rightPending = false
  writes += 1
}
```

Run it:

```sh
.build/debug/tla examples/swift-source/Race.swift
```

The command exits with status 12:

```text
Starting... (2026-12-26 20:51:49)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:51:49.
Error: Invariant writesReflectValue is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ leftBegan = FALSE
/\ leftPending = FALSE
/\ leftRead = 0
/\ rightBegan = FALSE
/\ rightPending = FALSE
/\ rightRead = 0
/\ value = 0
/\ writes = 0

State 2: <beginLeft line 8, col 14 to line 8, col 202 of module Race>
/\ leftBegan = TRUE
/\ leftPending = TRUE
/\ leftRead = 0
/\ rightBegan = FALSE
/\ rightPending = FALSE
/\ rightRead = 0
/\ value = 0
/\ writes = 0

State 3: <beginRight line 10, col 15 to line 10, col 204 of module Race>
/\ leftBegan = TRUE
/\ leftPending = TRUE
/\ leftRead = 0
/\ rightBegan = TRUE
/\ rightPending = TRUE
/\ rightRead = 0
/\ value = 0
/\ writes = 0

State 4: <commitLeft line 12, col 15 to line 12, col 226 of module Race>
/\ leftBegan = TRUE
/\ leftPending = FALSE
/\ leftRead = 0
/\ rightBegan = TRUE
/\ rightPending = TRUE
/\ rightRead = 0
/\ value = 1
/\ writes = 1

State 5: <commitRight line 14, col 16 to line 14, col 229 of module Race>
/\ leftBegan = TRUE
/\ leftPending = FALSE
/\ leftRead = 0
/\ rightBegan = TRUE
/\ rightPending = FALSE
/\ rightRead = 0
/\ value = 1
/\ writes = 2

12 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
```

## The error line

```text
Error: Invariant writesReflectValue is violated.
```

This names the invariant that returned `false`. Here the invariant reads `writes != 2 || value == 2`, so it fails when two writes have completed and `value` is not 2.

## The behavior

`The behavior up to this point is:` introduces the trace. Each `State` block is one state, and the first state is the initial predicate (`<Initial predicate>`), the values declared at the top of the file.

Later states carry an action label. `State 2` was produced by `beginLeft`, `State 3` by `beginRight`, `State 4` by `commitLeft` and `State 5` by `commitRight`. The values after each label are the complete state after that action: every state variable is printed, not only the ones that changed. In a trace with several variables, each assignment is on its own `/\` line.

The line and column numbers in the action label refer to the generated TLA+ module, not back to the Swift source. For a `.tla` input they refer to that module. The variable order in a state is alphabetical.

The failure is visible in `State 5`:

- `beginLeft` and `beginRight` both read `value = 0` into `leftRead` and `rightRead`.
- `commitLeft` writes `value = 1` and completes one write.
- `commitRight` also writes `0 + 1 = 1`, not `2`, and completes the second write. Now `writes = 2` and `value = 1`, so `writesReflectValue` is false.

The two writers losing each other's update is exactly the race the invariant was written to catch. The trace is the sequence of calls that leads to it; nothing in the Swift file has to specify that sequence.

## The summary

```text
12 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
```

- **States generated** counts transitions the checker evaluated, including ones that led to a state already seen.
- **Distinct states found** counts unique states in the explored set.
- **States left on queue** counts states that had not been expanded when the run stopped at the violation.
- **Depth** is the length of the longest explored path from an initial state, which is the number of states in the trace here.

A passing run prints `Model checking completed. No error has been found.` and exits 0. A deadlock prints `Error: Deadlock reached.` and exits 11; see [Checking TLA+ files](checking-tla.md) for that trace. Any non-zero exit means no conclusion for the states that were not explored.
