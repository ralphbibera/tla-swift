# Separate models

This page shows how to keep a Swift model in its own `[name].tla.swift` file and to compile it with the code under test. Classes, functions in several files, and splitting an operation into separate actions by hand work.

## Name the model file

Name a model that is separate from your code `[name].tla.swift`, such as `bank.tla.swift` next to `bank.swift`. The name is a convention. The CLI checks it like any other `.swift` file and uses `bank` as the TLA+ module name.

Save this as `bank.tla.swift`:

```swift
// bank.tla.swift
var balance: Int = 0
func withdraw() {
  if balance < 1 { return }
  balance -= 1
}
/// @always
func nonnegative() -> Bool { return balance >= 0 }
```

Running `.build/debug/tla bank.tla.swift` passes:

```text
Model checking completed. No error has been found.
1 states generated, 1 distinct states found, 0 states left on queue.
```

The CLI also takes a glob. Quote it so your shell passes it through:

```shell
.build/debug/tla "*.tla.swift"
```

It checks the same file and passes:

```text
Model checking completed. No error has been found.
1 states generated, 1 distinct states found, 0 states left on queue.
```

## Compile the code under test with the model

Swift files passed in one command are compiled as one module, so a model can call functions and use types from another file without an import. There is no import statement or import path in the Swift model subset.

When any input is named `[name].tla.swift`, the first such file is the model file, the other files are helpers, and `[name]` is the TLA+ module name. Without a `.tla.swift` input, the first file is the model file and supplies the module name. A helper file can define functions, types, and state variables; only functions declared in the model file become actions, invariants, and checks.

This is the code under test, `Store.swift`:

```swift
// Store.swift
func deposit(current: Int, amount: Int) -> Int {
  return current + amount
}
```

This model, `Model.tla.swift`, calls it:

```swift
// Model.tla.swift
var balance: Int = 2
func add() {
  if balance >= 3 { return }
  balance = deposit(current: balance, amount: 1)
}
/// @always
func small() -> Bool { return balance < 4 }
```

Run both files together:

```sh
.build/debug/tla Model.tla.swift Store.swift
```

The check passes with 2 distinct states:

```text
Model checking completed. No error has been found.
2 states generated, 2 distinct states found, 0 states left on queue.
```

An error in a helper file names that file and its line, not the model file.

## Keep the state in the model file

State can live in any compiled file. Every top-level `var` or `let` in the model and its helper files is a state variable, and the trace prints every one of them by name.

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

State 3: <withdraw(2) line 16, col 21 to line 16, col 123 of module ClassFail>
account = [balance |-> -1]
```

### Shared instances

When a class instance is reachable from more than one variable or field, TLA-swift stores every instance of the class in one hidden heap state variable. Each class-typed variable, property, parameter, optional and array element holds an instance id. Reading `account.balance` reads the instance record from the heap, and writing through any name updates the one shared record. `===` and `!==` compare instance ids. `==` is only allowed when the class defines its own equality function.

This model copies the same account into `alias` and subtracts through the second name. The invariant catches the mistake at once:

```swift
final class Account {
  var balance: Int = 10
}
var account = Account()
var alias = account

func transfer() {
  if account === alias && alias.balance > 0 { alias.balance -= 1 }
}

func conserved() -> Bool { return account.balance == 10 }
```

Save this as `SelfTransfer.swift` and run `.build/debug/tla SelfTransfer.swift`. It fails with exit status 12:

```text
Error: Invariant conserved is violated.
Error: The behavior up to this point is:
/\ account = 1
/\ alias = 1
/\ TlaSwiftHeap_Account = <<[balance |-> 9]>>
```

Correcting the transfer to subtract through one name and add through the other keeps both names on the same record, so the balance returns to 10:

```swift
final class Account {
  var balance: Int = 10
}
var account = Account()
var alias = account

func transfer() {
  if account === alias {
    account.balance -= 1
    alias.balance += 1
  }
}

func conserved() -> Bool { return account.balance == 10 }
```

Save this as `SelfTransferGood.swift` and run `.build/debug/tla SelfTransferGood.swift`:

```text
Model checking completed. No error has been found.
2 states generated, 1 distinct states found, 0 states left on queue.
```

Records inside a struct are copied, but a class-valued field is still an id. Copying the struct therefore copies the reference: changing the account through either copy changes both. An array element works the same way, so `[account, account]` holds two ids for one instance.

### Instances created in actions

`Account()` inside an action allocates the next free instance id. After every step the translator renumbers reachable instances in traversal order from the state variables and drops instances that are no longer reachable, so unreachable temporary instances do not add states or ids. Save this as `CreateInstance.swift` and run `.build/debug/tla CreateInstance.swift`:

```swift
final class Account {
  var balance: Int = 0
}
var account = Account()

func replace() {
  if account.balance == 0 {
    let next = Account()
    next.balance = 1
    account = next
  }
}

func within() -> Bool { return account.balance <= 1 }
```

```text
Model checking completed. No error has been found.
3 states generated, 2 distinct states found, 0 states left on queue.
```

TLA-swift allows at most 3 instances of each class in one state. Creating an instance when the bound is full is disabled; the run prints a note when a class can reach the bound. Increase the model or split the state-space rule if you need a larger bound.

### Weak references

A `weak` class property is cleared to `nil` when its target is no longer reachable from any strong root. Save this as `WeakRef.swift` and run `.build/debug/tla WeakRef.swift`:

```swift
final class Node {
  var value: Int = 0
  weak var buddy: Node? = nil
}
var first = Node()
var second = Node()
var spare = Node()

func swap() {
  if first.value == 0 {
    first.value = 1
    second.value = 1
    first.buddy = second
    second = spare
  }
}

func cleared() -> Bool { return first.value == 0 || first.buddy == nil }
```

```text
Model checking completed. No error has been found.
3 states generated, 2 distinct states found, 0 states left on queue.
```

Classes used only as a single unshared instance keep the record form shown above. `deinit`, class inheritance and overrides, and closures that capture `self` are refused with their line and a reason; use explicit actions or a value struct for those patterns.

### Export a class

A top-level `final class` that no top-level variable instantiates is exported: TLA-swift creates one instance state variable named `Class_this` (TLA+ identifiers cannot contain the `$` in tla-ts's `Class$this`). Its `Void` methods become actions named `Class_method`, and its `Bool` methods with no parameters become invariants. Save this as `ExportClass.swift`:

```swift
final class History {
  var entries: [String] = []
  var index: Int = 0

  func push(entry: String) {
    if self.entries.count == 2 { self.entries.removeFirst() }
    self.entries.append(entry)
    self.index = self.entries.count - 1
  }

  func undo() {
    if self.index > 0 { self.index -= 1 }
  }

  func withinBounds() -> Bool {
    return self.index >= 0 && self.index <= 2
  }
}
```

Running `.build/debug/tla ExportClass.swift` passes with 22 distinct states:

```text
Model checking completed. No error has been found.
89 states generated, 22 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

Change the guard in `undo` to `if self.index >= 0` so an undo after the start reads past the list. Save this as `ExportClassFail.swift`:

```swift
final class History {
  var entries: [String] = []
  var index: Int = 0

  func push(entry: String) {
    if self.entries.count == 2 { self.entries.removeFirst() }
    self.entries.append(entry)
    self.index = self.entries.count - 1
  }

  func undo() {
    if self.index >= 0 { self.index -= 1 }
  }

  func withinBounds() -> Bool {
    return self.index >= 0 && self.index <= 2
  }
}
```

Running `.build/debug/tla ExportClassFail.swift` fails with exit status 12:

```text
Error: Invariant History_withinBounds is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
History_this = [entries |-> <<>>, index |-> 0]

State 2: <History_undo line 20, col 17 to line 20, col 150 of module ExportClassFail>
History_this = [entries |-> <<>>, index |-> -1]
```

An exported class whose methods can change state is capped at 1,000 distinct states. When the cap is reached the check stops with exit status 75 and reports that it stopped after more than 1,000 states, so add a `@constraint` method to keep the search smaller.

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

Here `pending = -1` stands for "no save in flight". You can also declare `var pending: Int? = nil` and use `if pending == nil`; optionals are supported. Running `.build/debug/tla save.swift` finds an edit that lands while the save is pending:

```text
Parsing file /save.swift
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
Semantic processing of module save
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module save
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant cleanMeansSaved is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ draft = 0
/\ pending = -1
/\ isDirty = FALSE
/\ saved = 0

State 2: <beginSave line 18, col 14 to line 18, col 112 of module save>
/\ draft = 0
/\ pending = 0
/\ isDirty = FALSE
/\ saved = 0

State 3: <edit line 16, col 9 to line 16, col 105 of module save>
/\ draft = 1
/\ pending = 0
/\ isDirty = TRUE
/\ saved = 0

State 4: <finishSave line 20, col 15 to line 20, col 111 of module save>
/\ draft = 1
/\ pending = -1
/\ isDirty = FALSE
/\ saved = 0

13 states generated, 12 distinct states found, 5 states left on queue.
The depth of the complete state graph search is 4.
Finished in 00s at <time>
```

`finishSave` clears `isDirty` after an edit it didn't save.

### Check a directory as a service

Not supported yet. A Swift model has no service abstraction, so concurrent calls and requests that finish in any order have no model yet; splitting a service step into separate actions as above works today.
