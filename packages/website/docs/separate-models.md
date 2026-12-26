# Separate models

This page shows how TLA-ts keeps a model in its own `[name].tla.ts` file and imports the code under test into it. TLA-swift reads a single Swift file, so the sections about importing code and services are not supported yet. Classes and splitting an operation into separate actions by hand work.

## Name the model file

Not supported yet. A Swift model is one file, and the file name gives the TLA+ module name; a TLA+ model keeps the conventional `Module.tla` with `Module.cfg` today.

## Import the code under test

Not supported yet. A Swift file has no imports in the model subset, and a function cannot call another function; put the state and the actions that change it in the one file you pass to `.build/debug/tla`.

## Write import paths that Swift resolves

Not supported yet. There are no import paths in a Swift model; a TLA+ module reads its `EXTENDS` modules from its own directory and the bundled module set, as [Checking TLA+ files](/checking-tla) describes.

## Keep the state in the model file

TLA-swift keeps all state in the file you pass. Every top-level `var` or `let` is a state variable, and the trace prints every one of them by name.

## Classes

A class instance held by a top-level `var` is one record state variable. A call to a method from an action runs the method body with `self` bound to that instance. Save this as `Class.swift`:

```swift
final class Account {
  var balance: Int = 2

  func withdraw(amount: Int) {
    self.balance -= amount
  }
}

var account = Account()

func withdraw(amount: Int) {
  if amount < 1 || amount > 2 { return }
  if account.balance < amount { return }
  account.withdraw(amount: amount)
}

func noOverdraft() -> Bool { return account.balance >= 0 }
```

Running `.build/debug/tla Class.swift` passes with 3 distinct states:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
```

Remove the guard in `withdraw` that keeps the balance non-negative. Save this as `ClassFail.swift`:

```swift
final class Account {
  var balance: Int = 2

  func withdraw(amount: Int) {
    self.balance -= amount
  }
}

var account = Account()

func withdraw(amount: Int) {
  if amount < 1 || amount > 2 { return }
  account.withdraw(amount: amount)
}

func noOverdraft() -> Bool { return account.balance >= 0 }
```

Running `.build/debug/tla ClassFail.swift` fails with exit status 12 and the instance as one record:

```text
Error: Invariant noOverdraft is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
account = [balance |-> 2]

State 3: <withdraw(2) line 15, col 21 to line 15, col 123 of module ClassFail>
account = [balance |-> -1]
```

### Export a class

Not supported yet. Only free functions are compiled; there is no implicit instance whose methods are called as actions today.

## Async functions

Not supported yet. Swift concurrency is not translated, and an action runs to its end in one step.

### Split the function

This works by hand today. Model the operation as one action per part, so other actions can run between the parts. Save this as `save.swift`:

```swift
var draft: Int = 0
var saved: Int = 0
var pending: Int = -1
var isDirty: Bool = false

func edit() {
  if draft == 3 { return }
  draft += 1
  isDirty = true
}

func beginSave() {
  if pending != -1 { return }
  pending = draft
}

func finishSave() {
  if pending == -1 { return }
  saved = pending
  pending = -1
  isDirty = false
}

/// @always
func cleanMeansSaved() -> Bool { return isDirty || saved == draft }
```

Here `pending = -1` stands for "no save in flight", because optionals are not supported yet. Running `.build/debug/tla save.swift` finds an edit that lands while the save is pending:

```text
Error: Invariant cleanMeansSaved is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ pending = -1
/\ draft = 0
/\ saved = 0
/\ isDirty = FALSE

State 2: <beginSave line 17, col 14 to line 17, col 112 of module save>
/\ pending = 0
/\ draft = 0
/\ saved = 0
/\ isDirty = FALSE

State 3: <edit line 15, col 9 to line 15, col 105 of module save>
/\ pending = 0
/\ draft = 1
/\ saved = 0
/\ isDirty = TRUE

State 4: <finishSave line 19, col 15 to line 19, col 111 of module save>
/\ pending = -1
/\ draft = 1
/\ saved = 0
/\ isDirty = FALSE

13 states generated, 12 distinct states found, 5 states left on queue.
The depth of the complete state graph search is 4.
```

`finishSave` clears `isDirty` after an edit it didn't save.

### Check a directory as a service

Not supported yet. The command takes one file, so concurrent calls and requests that finish in any order have no model yet; splitting a service step into separate actions as above works today.
