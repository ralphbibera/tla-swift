# Swift source examples

Build the `tla` command and run it against each example:

```sh
swift build
.build/debug/tla examples/swift-source/Counter.swift
.build/debug/tla examples/swift-source/Race.swift
.build/debug/tla examples/swift-source/BankTransfer.swift
.build/debug/tla examples/swift-source/BoundedQueue.swift
.build/debug/tla examples/swift-source/AsyncCache.swift
.build/debug/tla tlapm examples/swift-source/ProvableLedger.swift
```

Each output below leaves out the first two lines, which name the version, the seed and the machine. Line numbers in traces depend on the version of the Swift compiler.

## `Counter.swift`

A counter that stops at zero and three. Both `@always` rules hold in all four states.

```text
state: count
actions: increment(), decrement()
rules: nonNegative, atMostThree
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Starting... (2027-01-01 00:11:13)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2027-01-01 00:11:13.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 1.1E-18
9 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
Finished in 00s at (2027-01-01 00:11:13)
```

Exit status: `0`.

## `Race.swift`

Two writers read `value` before either writes it back. The rule `writesReflectValue` fails when both write from the same old value.

```text
state: value, leftRead, rightRead, leftPending, rightPending, leftBegan, rightBegan, writes
actions: beginLeft(), beginRight(), commitLeft(), commitRight()
rules: writesReflectValue
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Starting... (2027-01-01 00:11:15)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2027-01-01 00:11:15.
Error: Invariant writesReflectValue is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
G = [ leftBegan |-> FALSE,
  value |-> 0,
  leftRead |-> 0,
  leftPending |-> FALSE,
  rightBegan |-> FALSE,
  rightRead |-> 0,
  rightPending |-> FALSE,
  writes |-> 0 ]

State 2: <beginLeft line 189, col 3 to line 190, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 0,
  leftRead |-> 0,
  leftPending |-> TRUE,
  rightBegan |-> FALSE,
  rightRead |-> 0,
  rightPending |-> FALSE,
  writes |-> 0 ]

State 3: <beginRight line 194, col 3 to line 195, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 0,
  leftRead |-> 0,
  leftPending |-> TRUE,
  rightBegan |-> TRUE,
  rightRead |-> 0,
  rightPending |-> TRUE,
  writes |-> 0 ]

State 4: <commitLeft line 199, col 3 to line 200, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 1,
  leftRead |-> 0,
  leftPending |-> FALSE,
  rightBegan |-> TRUE,
  rightRead |-> 0,
  rightPending |-> TRUE,
  writes |-> 1 ]

State 5: <commitRight line 204, col 3 to line 205, col 16 of module Program>
G = [ leftBegan |-> TRUE,
  value |-> 1,
  leftRead |-> 0,
  leftPending |-> FALSE,
  rightBegan |-> TRUE,
  rightRead |-> 0,
  rightPending |-> FALSE,
  writes |-> 2 ]

29 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at (2027-01-01 00:11:15)
```

Exit status: `12`.

## `BankTransfer.swift`

A transfer checks only that the amount isn't more than the balance. A transfer of -3 breaks `noOverdraft` in one step, while `keepsTotal` still holds.

```text
state: checking, savings
actions: transferToSavings(amount:), transferToChecking(amount:)
rules: keepsTotal, noOverdraft
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Starting... (2027-01-01 00:11:17)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2027-01-01 00:11:18.
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
G = [checking |-> 2, savings |-> 2]

State 2: <transferToSavings(-3) line 120, col 3 to line 121, col 16 of module Program>
G = [checking |-> 5, savings |-> -1]

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
Finished in 00s at (2027-01-01 00:11:18)
```

Exit status: `12`.

## `BoundedQueue.swift`

A queue in an array with guards for a full and an empty queue.

```text
state: queue, lastDequeued
actions: enqueue(job:), dequeue()
rules: withinCapacity, emptyQueueHasNoHead
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Starting... (2027-01-01 00:11:22)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2027-01-01 00:11:22.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 4.2E-15
641 states generated, 160 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 6.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 4 and the 95th percentile is 4).
Finished in 00s at (2027-01-01 00:11:22)
```

Exit status: `0`.

## `AsyncCache.swift`

An actor checks `hasEntry`, waits at `await fetchFromNetwork()`, and then records the load. Two calls pass the check before either sets `hasEntry`. The output is shortened: `H` holds the fields of the actor, and `...` stands for the other variables.

```text
state: ImageCache
actions: ImageCache.fetchFromNetwork(), ImageCache.load()
rules: loadsAtMostOnce
search: every order of up to 6 calls
up to 2 calls of each async function at once, interleaved where an await can let other code run
Starting... (2027-01-01 00:11:24)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2027-01-01 00:11:24.
Error: Invariant loadsAtMostOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
...
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
...
State 2: <load (call 1) starts>
...
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
...
State 3: <load (call 2) starts>
...
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
...
State 4: <load (call 1) resumes>
...
/\ H = <<[hasEntry |-> TRUE, loads |-> 1, cls |-> "ImageCache"]>>
...
State 5: <load (call 2) resumes>
...
/\ H = <<[hasEntry |-> TRUE, loads |-> 2, cls |-> "ImageCache"]>>
...

31 states generated, 20 distinct states found, 7 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at (2027-01-01 00:11:24)
```

Exit status: `12`.

## `ProvableLedger.swift`

A ledger whose totals have no upper bound. `tla tlapm` proves with Z3 that each completed call keeps the rules, for every integer. It treats `Int` as unbounded, so it doesn't prove that the totals never overflow.

```text
(* created new ".tlacache/ProvableLedger.tlaps/ProvableLedger.thy" *)
(* fingerprints written in ".tlacache/ProvableLedger.tlaps/fingerprints" *)
Note: Swift proofs cover completed calls. They do not prove that calls never trap.
NOT COVERED by this result: code outside that sets totalDeposited directly
NOT COVERED by this result: code outside that sets totalWithdrawn directly
File "/path/to/ProvableLedger.tla", line 1, character 1 to line 23, character 4:
[INFO]: All 6 obligations proved.
```

Exit status: `0`.
