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

## `Counter.swift`

A bounded counter with `@always` invariants and early-return preconditions. Output:

```text
TLA-swift checked for count numbers in -3..3
Starting... (2026-12-30 12:54:48)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-30 12:54:48.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 6.5E-19
7 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
Finished in 00s at (2026-12-30 12:54:48)
```

Exit status: `0`.

## `Race.swift`

Two writers snapshot `value` before either writes it back. The `@always` invariant `writesReflectValue` fails when both writes complete from the same stale snapshot. Output:

```text
Starting... (2026-12-30 12:54:48)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-30 12:54:48.
Error: Invariant writesReflectValue is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ rightPending = FALSE
/\ rightBegan = FALSE
/\ leftPending = FALSE
/\ value = 0
/\ leftBegan = FALSE
/\ writes = 0
/\ leftRead = 0
/\ rightRead = 0

State 2: <beginLeft line 62, col 14 to line 62, col 202 of module Race>
/\ rightPending = FALSE
/\ rightBegan = FALSE
/\ leftPending = TRUE
/\ value = 0
/\ leftBegan = TRUE
/\ writes = 0
/\ leftRead = 0
/\ rightRead = 0

State 3: <beginRight line 64, col 15 to line 64, col 204 of module Race>
/\ rightPending = TRUE
/\ rightBegan = TRUE
/\ leftPending = TRUE
/\ value = 0
/\ leftBegan = TRUE
/\ writes = 0
/\ leftRead = 0
/\ rightRead = 0

State 4: <commitLeft line 66, col 15 to line 66, col 226 of module Race>
/\ rightPending = TRUE
/\ rightBegan = TRUE
/\ leftPending = FALSE
/\ value = 1
/\ leftBegan = TRUE
/\ writes = 1
/\ leftRead = 0
/\ rightRead = 0

State 5: <commitRight line 68, col 16 to line 68, col 229 of module Race>
/\ rightPending = FALSE
/\ rightBegan = TRUE
/\ leftPending = FALSE
/\ value = 1
/\ leftBegan = TRUE
/\ writes = 2
/\ leftRead = 0
/\ rightRead = 0

12 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at (2026-12-30 12:54:48)
```

Exit status: `12`.

## `BankTransfer.swift`

Two accounts transfer an `Int` amount guarded only against exceeding the sender's balance. Because `amount <= 0` is missing, `tla` catches a negative transfer (`-3`) violating `noOverdraft` in one step while `keepsTotal` still holds. Output:

```text
TLA-swift calls transferToSavings with numbers in -3..3
TLA-swift calls transferToChecking with numbers in -3..3
TLA-swift checked for checking numbers in -3..3
TLA-swift checked for savings numbers in -3..3
Starting... (2026-12-30 12:54:48)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-30 12:54:48.
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ checking = 2
/\ savings = 2

State 2: <transferToSavings(-3) line 62, col 30 to line 62, col 119 of module BankTransfer>
/\ checking = 5
/\ savings = -1

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
Finished in 00s at (2026-12-30 12:54:48)
```

Exit status: `12`.

## `BoundedQueue.swift`

A bounded FIFO queue storing an `enum Job` in an `Array` with capacity and emptiness guards. Output:

```text
TLA-swift checked for queue arrays up to length 3
Starting... (2026-12-30 12:54:48)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-30 12:54:48.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 1.3E-15
313 states generated, 160 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 6.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 4 and the 95th percentile is 4).
Finished in 00s at (2026-12-30 12:54:48)
```

Exit status: `0`.

## `AsyncCache.swift`

A Swift `actor` checks `hasEntry`, suspends inside `await fetchFromNetwork()`, and then records the load. Two concurrent calls pass the guard before either sets `hasEntry = true`, violating `loadsAtMostOnce`. Output:

```text
state: ImageCache
actions: ImageCache.fetchFromNetwork(), ImageCache.load()
rules: loadsAtMostOnce
search: every order of up to 6 calls
up to 2 calls of each async function at once, interleaved where an await can let other code run
Starting... (2026-12-31 15:41:20)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-31 15:41:20.
Error: Invariant loadsAtMostOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ SilStarted = 0
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
/\ state = 1
/\ SilTasks = [ fetchFromNetwork |->
      <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>>,
  load |-> <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>> ]

State 2: <load (call 1) starts>
/\ SilStarted = 1
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
/\ state = 1
/\ SilTasks = [ fetchFromNetwork |->
      <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>>,
  load |->
      << [ stack |->
               << [ pc |-> "F1_fetchFromNetwork_resume1",
                    live |-> <<>>,
                    on |-> 1 ],
                  [pc |-> "F2_load_resume1", live |-> <<1>>, on |-> -2] >>,
           reply |-> 0 ],
         [stack |-> <<>>, reply |-> 0] >> ]

State 3: <load (call 2) starts>
/\ SilStarted = 2
/\ H = <<[hasEntry |-> FALSE, loads |-> 0, cls |-> "ImageCache"]>>
/\ state = 1
/\ SilTasks = [ fetchFromNetwork |->
      <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>>,
  load |->
      << [ stack |->
               << [ pc |-> "F1_fetchFromNetwork_resume1",
                    live |-> <<>>,
                    on |-> 1 ],
                  [pc |-> "F2_load_resume1", live |-> <<1>>, on |-> -2] >>,
           reply |-> 0 ],
         [ stack |->
               << [ pc |-> "F1_fetchFromNetwork_resume1",
                    live |-> <<>>,
                    on |-> 1 ],
                  [pc |-> "F2_load_resume1", live |-> <<1>>, on |-> -2] >>,
           reply |-> 0 ] >> ]

State 4: <load (call 1) resumes>
/\ SilStarted = 2
/\ H = <<[hasEntry |-> TRUE, loads |-> 1, cls |-> "ImageCache"]>>
/\ state = 1
/\ SilTasks = [ fetchFromNetwork |->
      <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>>,
  load |->
      << [stack |-> <<>>, reply |-> 0],
         [ stack |->
               << [ pc |-> "F1_fetchFromNetwork_resume1",
                    live |-> <<>>,
                    on |-> 1 ],
                  [pc |-> "F2_load_resume1", live |-> <<1>>, on |-> -2] >>,
           reply |-> 0 ] >> ]

State 5: <load (call 2) resumes>
/\ SilStarted = 2
/\ H = <<[hasEntry |-> TRUE, loads |-> 2, cls |-> "ImageCache"]>>
/\ state = 1
/\ SilTasks = [ fetchFromNetwork |->
      <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>>,
  load |-> <<[stack |-> <<>>, reply |-> 0], [stack |-> <<>>, reply |-> 0]>> ]

48 states generated, 30 distinct states found, 13 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at (2026-12-31 15:41:20)
```

Exit status: `12`.

## `ProvableLedger.swift`

An unbounded deposit/withdrawal ledger whose invariants (`nonNegativeBalance` and `totalsNonNegative`) are inductive over all integers. Finite model checking does not terminate because `totalDeposited` has no upper bound; `tla tlapm` proves the inductive step obligations with Z3 and uses `PTL` (LS4, shipped with TLAPS) for the final temporal-induction theorems.

On a machine with Z3 on `PATH` and without LS4 (`ptl_to_trp`), 19 of the 22 obligations are proved by Z3 and only the 3 `PTL` obligations fail (path abbreviated below):

```text
Executable "ptl_to_trp" not found in this PATH:
...
LS4 is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH.
(* created new ".tlacache/ProvableLedger.tlaps/ProvableLedger.thy" *)
(* fingerprints written in ".tlacache/ProvableLedger.tlaps/fingerprints" *)
File "/path/to/ProvableLedger.tla", line 47, characters 37-38:
[ERROR]: Could not prove or check:
           ASSUME NEW VARIABLE totalDeposited,
                  NEW VARIABLE totalWithdrawn,
                  Inv == /\ TypeOK
                         /\ nonNegativeBalance
                         /\ totalsNonNegative,
                  Invariance ,
                  PTL
           PROVE  Spec => []totalsNonNegative
File "/path/to/ProvableLedger.tla", line 45, characters 38-39:
[ERROR]: Could not prove or check:
           ASSUME NEW VARIABLE totalDeposited,
                  NEW VARIABLE totalWithdrawn,
                  Inv == /\ TypeOK
                         /\ nonNegativeBalance
                         /\ totalsNonNegative,
                  Invariance ,
                  PTL
           PROVE  Spec => []nonNegativeBalance
File "/path/to/ProvableLedger.tla", line 43, characters 10-11:
[ERROR]: Could not prove or check:
           ASSUME NEW VARIABLE totalDeposited,
                  NEW VARIABLE totalWithdrawn,
                  Spec == Init /\ [][Next]_vars,
                  <1>1 ,
                  <1>2 ,
                  PTL
           PROVE  Spec => []Inv
File "/path/to/ProvableLedger.tla", line 1, character 1 to line 49, character 4:
[ERROR]: 3/22 obligations failed.
There were backend errors processing module `"ProvableLedger"`.
 tlapm ending abnormally with Failure("backend errors: there are unproved obligations")
Raised at Stdlib.failwith in file "stdlib.ml", line 29, characters 17-33
Called from Tlapm_lib.process_module in file "src/tlapm_lib.ml", lines 492-493, characters 12-37
Called from Tlapm_lib.main.f in file "src/tlapm_lib.ml", line 640, characters 23-43
Called from Stdlib__List.fold_left in file "list.ml", line 125, characters 24-34
Called from Tlapm_lib.main in file "src/tlapm_lib.ml", line 643, characters 13-40
Called from Tlapm_lib.init in file "src/tlapm_lib.ml", line 659, characters 8-59
```

Exit status: `3` (missing LS4 for the 3 `PTL` obligations; all 19 Z3 obligations passed). Install TLAPS so `ptl_to_trp` and `ls4` are on `PATH` to discharge all 22 obligations. Note also that `tla tlapm` models `Int` as unbounded integers, so it does not prove absence of `Int` overflow at runtime.
