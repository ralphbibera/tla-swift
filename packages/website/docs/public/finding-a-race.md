# Find a race condition

This guide models a check-then-act race, where two clients read a balance and then write it back. You run TLA-swift to get the interleaving that loses a deposit, then fix the write and run it again.

## The bug you're looking for

A deposit reads the balance, adds 1, and writes the result. Two clients, `left` and `right`, each deposit once. The balance starts at 0, so it must end at 2.

The deposit has two steps, and another client can act between them. To let TLA-swift try that, write each step as its own action. TLA-swift calls every action from every state, so it tries every order of the calls.

## Model the deposit

Create `Deposit.swift`:

```swift
var balance: Int = 0
var leftSeen: Int = -1
var rightSeen: Int = -1
var leftPending: Bool = false
var rightPending: Bool = false
var leftDone: Bool = false
var rightDone: Bool = false

/// @always
func countsEveryDeposit() -> Bool {
  return !(leftDone && rightDone) || balance == 2
}

func readLeft() {
  if leftDone || leftPending { return }
  leftSeen = balance
  leftPending = true
}

func readRight() {
  if rightDone || rightPending { return }
  rightSeen = balance
  rightPending = true
}

func writeLeft() {
  if !leftPending { return }
  balance = leftSeen + 1
  leftPending = false
  leftDone = true
}

func writeRight() {
  if !rightPending { return }
  balance = rightSeen + 1
  rightPending = false
  rightDone = true
}
```

The model has seven state variables:

- `balance` is the shared value.
- `leftSeen` and `rightSeen` hold the balance each client read and hasn't written yet. `-1` means the client holds no read.
- `leftPending` and `rightPending` say whether a client has a read waiting to be written.
- `leftDone` and `rightDone` record which clients finished their deposit.

The `read` and `write` functions are the actions. The early `return` lines say when a call can run. A client reads once, and writes only after a read.

`countsEveryDeposit` is the invariant. It says that once both clients are done, the balance is 2.

## Run the model

```shell
.build/debug/tla Deposit.swift
```

```text
Parsing file /Deposit.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Deposit
Linting of module Deposit
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant countsEveryDeposit is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ balance = 0
/\ rightPending = FALSE
/\ leftPending = FALSE
/\ leftSeen = -1
/\ rightSeen = -1
/\ leftDone = FALSE
/\ rightDone = FALSE

State 2: <readLeft line 65, col 13 to line 65, col 201 of module Deposit>
/\ balance = 0
/\ rightPending = FALSE
/\ leftPending = TRUE
/\ leftSeen = 0
/\ rightSeen = -1
/\ leftDone = FALSE
/\ rightDone = FALSE

State 3: <readRight line 67, col 14 to line 67, col 204 of module Deposit>
/\ balance = 0
/\ rightPending = TRUE
/\ leftPending = TRUE
/\ leftSeen = 0
/\ rightSeen = 0
/\ leftDone = FALSE
/\ rightDone = FALSE

State 4: <writeLeft line 69, col 14 to line 69, col 197 of module Deposit>
/\ balance = 1
/\ rightPending = TRUE
/\ leftPending = FALSE
/\ leftSeen = 0
/\ rightSeen = 0
/\ leftDone = TRUE
/\ rightDone = FALSE

State 5: <writeRight line 71, col 15 to line 71, col 200 of module Deposit>
/\ balance = 1
/\ rightPending = FALSE
/\ leftPending = FALSE
/\ leftSeen = 0
/\ rightSeen = 0
/\ leftDone = TRUE
/\ rightDone = TRUE

12 states generated, 11 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at <time>
```

The command exits with status 12.

## Read the interleaving

Each state lists every variable. The output uses TLA+ notation:

- `/\` joins the variables of one state.
- `TRUE` and `FALSE` are `true` and `false`.

The header of each state names the call that produced it:

1. `readLeft` stores 0 in `leftSeen`.
2. `readRight` stores 0 in `rightSeen`. Both clients now hold the same balance.
3. `writeLeft` sets `balance` to 1.
4. `writeRight` sets `balance` to 0 + 1, which is 1 again.

In state 5 both clients are done and `balance = 1`. The right write used a value that the left write had made stale. One deposit is lost.

You didn't write this order down. TLA-swift reached it by calling all four actions from each state.

The line and column after each action name point into the generated TLA+ module, not into `Deposit.swift`.

## Fix the write

Make `write` compare the balance with the value the client read. If they differ, drop the read so the client reads again. The translator only accepts early returns at the start of a function, so the drop is a separate action with the opposite guard. Save the full file as `DepositFixed.swift`:

```swift
var balance: Int = 0
var leftSeen: Int = -1
var rightSeen: Int = -1
var leftPending: Bool = false
var rightPending: Bool = false
var leftDone: Bool = false
var rightDone: Bool = false

/// @always
func countsEveryDeposit() -> Bool {
  return !(leftDone && rightDone) || balance == 2
}

func readLeft() {
  if leftDone || leftPending { return }
  leftSeen = balance
  leftPending = true
}

func readRight() {
  if rightDone || rightPending { return }
  rightSeen = balance
  rightPending = true
}

func writeLeft() {
  if !leftPending { return }
  if balance != leftSeen { return }
  balance = leftSeen + 1
  leftPending = false
  leftDone = true
}

func dropLeft() {
  if !leftPending { return }
  if balance == leftSeen { return }
  leftPending = false
}

func writeRight() {
  if !rightPending { return }
  if balance != rightSeen { return }
  balance = rightSeen + 1
  rightPending = false
  rightDone = true
}

func dropRight() {
  if !rightPending { return }
  if balance == rightSeen { return }
  rightPending = false
}
```

In this model the comparison and the assignment sit in one action, so no other call runs between them. Your real code must give the same guarantee, for example with a conditional update in the database.

Save the fixed model as `DepositFixed.swift`:

```swift
var balance: Int = 0
var leftSeen: Int = -1
var rightSeen: Int = -1
var leftPending: Bool = false
var rightPending: Bool = false
var leftDone: Bool = false
var rightDone: Bool = false

/// @always
func countsEveryDeposit() -> Bool {
  return !(leftDone && rightDone) || balance == 2
}

func readLeft() {
  if leftDone || leftPending { return }
  leftSeen = balance
  leftPending = true
}

func readRight() {
  if rightDone || rightPending { return }
  rightSeen = balance
  rightPending = true
}

func writeLeft() {
  if !leftPending { return }
  if balance != leftSeen { return }
  balance = leftSeen + 1
  leftPending = false
  leftDone = true
}

func dropLeft() {
  if !leftPending { return }
  if balance == leftSeen { return }
  leftPending = false
}

func writeRight() {
  if !rightPending { return }
  if balance != rightSeen { return }
  balance = rightSeen + 1
  rightPending = false
  rightDone = true
}

func dropRight() {
  if !rightPending { return }
  if balance == rightSeen { return }
  rightPending = false
}
```

## Run the fixed model

```shell
.build/debug/tla DepositFixed.swift
```

```text
Starting... (2026-12-26 22:59:37)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 22:59:37.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 2.3E-18
17 states generated, 14 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 5.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 2 and the 95th percentile is 2).
```

The command exits with status 0. The invariant held in all 14 distinct states.

## Confirm the model still deposits

A model that never finishes a deposit also passes `countsEveryDeposit`. Rule that out with an invariant you expect to fail. Create `DepositCheck.swift` from the fixed file with this function added:

```swift
var balance: Int = 0
var leftSeen: Int = -1
var rightSeen: Int = -1
var leftPending: Bool = false
var rightPending: Bool = false
var leftDone: Bool = false
var rightDone: Bool = false

/// @always
func countsEveryDeposit() -> Bool {
  return !(leftDone && rightDone) || balance == 2
}

func neverTwo() -> Bool { return balance < 2 }

func readLeft() {
  if leftDone || leftPending { return }
  leftSeen = balance
  leftPending = true
}

func readRight() {
  if rightDone || rightPending { return }
  rightSeen = balance
  rightPending = true
}

func writeLeft() {
  if !leftPending { return }
  if balance != leftSeen { return }
  balance = leftSeen + 1
  leftPending = false
  leftDone = true
}

func dropLeft() {
  if !leftPending { return }
  if balance == leftSeen { return }
  leftPending = false
}

func writeRight() {
  if !rightPending { return }
  if balance != rightSeen { return }
  balance = rightSeen + 1
  rightPending = false
  rightDone = true
}

func dropRight() {
  if !rightPending { return }
  if balance == rightSeen { return }
  rightPending = false
}
```

The run fails with `Invariant neverTwo is violated` and a 5-state trace that ends at `balance = 2` with both clients done:

Save the full check model as `DepositCheck.swift`:

```swift
var balance: Int = 0
var leftSeen: Int = -1
var rightSeen: Int = -1
var leftPending: Bool = false
var rightPending: Bool = false
var leftDone: Bool = false
var rightDone: Bool = false

/// @always
func countsEveryDeposit() -> Bool {
  return !(leftDone && rightDone) || balance == 2
}

func readLeft() {
  if leftDone || leftPending { return }
  leftSeen = balance
  leftPending = true
}

func readRight() {
  if rightDone || rightPending { return }
  rightSeen = balance
  rightPending = true
}

func writeLeft() {
  if !leftPending { return }
  if balance != leftSeen { return }
  balance = leftSeen + 1
  leftPending = false
  leftDone = true
}

func dropLeft() {
  if !leftPending { return }
  if balance == leftSeen { return }
  leftPending = false
}

func writeRight() {
  if !rightPending { return }
  if balance != rightSeen { return }
  balance = rightSeen + 1
  rightPending = false
  rightDone = true
}

func dropRight() {
  if !rightPending { return }
  if balance == rightSeen { return }
  rightPending = false
}

/// @always
func neverTwo() -> Bool { return balance < 2 }
```

Running `.build/debug/tla DepositCheck.swift` fails with:

```text
Parsing file /DepositCheck.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module DepositCheck
Linting of module DepositCheck
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant neverTwo is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ balance = 0
/\ rightPending = FALSE
/\ leftPending = FALSE
/\ leftSeen = -1
/\ rightSeen = -1
/\ leftDone = FALSE
/\ rightDone = FALSE

State 2: <readLeft line 65, col 13 to line 65, col 201 of module DepositCheck>
/\ balance = 0
/\ rightPending = FALSE
/\ leftPending = TRUE
/\ leftSeen = 0
/\ rightSeen = -1
/\ leftDone = FALSE
/\ rightDone = FALSE

State 3: <writeLeft line 69, col 14 to line 69, col 227 of module DepositCheck>
/\ balance = 1
/\ rightPending = FALSE
/\ leftPending = FALSE
/\ leftSeen = 0
/\ rightSeen = -1
/\ leftDone = TRUE
/\ rightDone = FALSE

State 4: <readRight line 67, col 14 to line 67, col 204 of module DepositCheck>
/\ balance = 1
/\ rightPending = TRUE
/\ leftPending = FALSE
/\ leftSeen = 0
/\ rightSeen = 1
/\ leftDone = TRUE
/\ rightDone = FALSE

State 5: <writeRight line 73, col 15 to line 73, col 231 of module DepositCheck>
/\ balance = 2
/\ rightPending = FALSE
/\ leftPending = FALSE
/\ leftSeen = 0
/\ rightSeen = 1
/\ leftDone = TRUE
/\ rightDone = TRUE

14 states generated, 13 distinct states found, 3 states left on queue.
The depth of the complete state graph search is 5.
Finished in 00s at <time>
```

That trace proves the fixed model can complete both deposits. Remove `neverTwo` once you've seen it.

## Check the async code itself

TLA-swift runs an `async` function as a series of steps: code between `await` points is one atomic step, and every `await` lets another call run. A loop whose path skips every `await` stays one atomic step on its own and counts against the 10,000-turn loop limit. It checks at most 2 concurrent calls of each async function.

Collection `for` loops over arrays, sets, dictionaries, `enumerated()` and `indices` are copied once before the loop; set and dictionary orders are explored in full. An actor serializes access to its fields inside one such step, but an `await` still suspends the call and lets another call enter the actor. Create `AsyncBank.swift`:

```swift
// AsyncBank.swift
actor Bank {
  var balance: Int = 1
  var paid: Int = 0
  func log() async {}
  func take() async {
    guard balance > 0 else { return }
    await log()
    balance -= 1
    paid += 1
  }
}
let bank = Bank()
/// @always
func ok() -> Bool { return bank.balance >= 0 }
```

Run the model:

```shell
.build/debug/tla AsyncBank.swift
```

The run fails:

```text
TLA-swift checked for at most 2 calls of each async function at the same time
Error: Invariant ok is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ bank.balance = 1
/\ bank.paid = 0

State 2: <take (call 1) starts>
/\ bank.balance = 1
/\ bank.paid = 0

State 3: <log (call 1) starts>
/\ bank.balance = 1
/\ bank.paid = 0

State 4: <take (call 2) starts>
/\ bank.balance = 1
/\ bank.paid = 0

State 5: <log (call 2) starts>
/\ bank.balance = 1
/\ bank.paid = 0

State 6: <take (call 1) continues after the await in line 8>
/\ bank.balance = 0
/\ bank.paid = 1

State 7: <take (call 2) continues after the await in line 8>
/\ bank.balance = -1
/\ bank.paid = 2
```

The trace names only the calls and the actor fields you wrote. `take` checks `balance > 0`, suspends at `await log()`, and another call enters before the first writes, so both calls pass the guard and the second write makes `balance` negative. Actor reentrancy is the async form of the read-then-write race.

Move the balance update before the `await` so the check and the write happen in the same step:

```swift
// AsyncBankFixed.swift
actor Bank {
  var balance: Int = 1
  var paid: Int = 0
  func log() async {}
  func take() async {
    guard balance > 0 else { return }
    balance -= 1
    await log()
    paid += 1
  }
}
let bank = Bank()
/// @always
func ok() -> Bool { return bank.balance >= 0 && bank.paid <= 1 }
```

Run the fixed model:

```shell
.build/debug/tla AsyncBankFixed.swift
```

```text
TLA-swift checked for at most 2 calls of each async function at the same time
Model checking completed. No error has been found.
```

Keeping the check and the write between one pair of awaits stops the race. Use an actor when state must stay isolated across `await` boundaries, and keep each check-then-act inside a single step between awaits.

## Next step

The invariant here only says what holds once both clients are done. To state that both clients do finish, you need a liveness property. [Temporal properties](/temporal-properties) shows how to write one with `@eventually` and `@fair`.
