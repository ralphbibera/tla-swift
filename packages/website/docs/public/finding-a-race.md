# Finding a race

Two callers can both read zero, add one and write one. The repository example `examples/swift-source/Race.swift` models each read and write as a separate action. It checks that two completed writes leave the value at two.

Run it from the repository root. This excerpt shows the calls and the final state.

```shell
tla examples/swift-source/Race.swift
```

```text
Error: Invariant writesReflectValue is violated.
State 1: <Initial predicate>
State 2: <beginLeft line 192, col 3 to line 193, col 16 of module Program>
State 3: <beginRight line 197, col 3 to line 198, col 16 of module Program>
State 4: <commitLeft line 202, col 3 to line 203, col 16 of module Program>
State 5: <commitRight line 207, col 3 to line 208, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 1,
  leftRead |-> 0,
  leftPending |-> FALSE,
  rightBegan |-> TRUE,
  rightRead |-> 0,
  rightPending |-> FALSE,
  writes |-> 2 ]

29 states generated, 11 distinct states found, 3 states left on queue.
```

The command exits with status 12. Both reads happen before either write. Each commit uses its saved zero, so the second write loses the first increment.

The model explicitly allows a switch between the read and the write. To assess a real implementation, check whether another caller can run there.
