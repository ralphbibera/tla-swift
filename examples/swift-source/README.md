# Swift source contracts

Run the compiler and model checker through the `tla` command:

```sh
swift build -j 2
.build/debug/tla examples/swift-source/Counter.swift
.build/debug/tla examples/swift-source/Race.swift
```

## `Counter.swift`

A bounded counter with `@always` invariants and early-return preconditions. Verified output:

```text
Finished computing initial states: 1 distinct state generated ...
Model checking completed. No error has been found.
7 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

Exit status: `0`.

## `Race.swift`

Two writers snapshot `value` before either writes it back. The `@always` invariant
`writesReflectValue` fails when both writes complete from the same stale snapshot.
Verified output:

```text
Finished computing initial states: 1 distinct state generated ...
Error: Invariant writesReflectValue is violated.
Error: The behavior up to this point is:
...
12 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
```

Exit status: `12`.
