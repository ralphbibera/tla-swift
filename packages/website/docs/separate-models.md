# Separate models

This page shows how TLA-ts keeps a model in its own `[name].tla.ts` file and imports the code under test into it. TLA-swift reads a single Swift file, so the sections about importing code, classes and services are not supported yet. Splitting an operation into separate actions by hand works.

## Name the model file

Not supported yet. A Swift model is one file, and the file name gives the TLA+ module name; a TLA+ model keeps the conventional `Module.tla` with `Module.cfg` today.

## Import the code under test

Not supported yet. A Swift file has no imports in the model subset, and a function cannot call another function; put the state and the actions that change it in the one file you pass to `.build/debug/tla`.

## Write import paths that Swift resolves

Not supported yet. There are no import paths in a Swift model; a TLA+ module reads its `EXTENDS` modules from its own directory and the bundled module set, as [Checking TLA+ files](/checking-tla) describes.

## Keep the state in the model file

TLA-swift keeps all state in the file you pass. Every top-level `var` or `let` is a state variable, and the trace prints every one of them by name.

## Classes

Not supported yet. State is a top-level `var` or `let` of a scalar or collection type; class instances are not state yet.

### Export a class

Not supported yet. Only free functions are compiled; there is no implicit instance whose methods are called as actions today.

## Async functions

Not supported yet. Swift concurrency is not translated, and an action runs to its end in one step.

### Split the function

This works by hand today. Model the operation as one action per part, so other actions can run between the parts. This model splits a save into `beginSave` and `finishSave`:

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

Here `pending = -1` stands for "no save in flight", because optionals are not supported yet. The run finds an edit that lands while the save is pending:

```text
Error: Invariant cleanMeansSaved is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ draft = 0
/\ isDirty = FALSE
/\ pending = -1
/\ saved = 0

State 2: <beginSave line 10, col 14 to line 10, col 112 of module save>
/\ draft = 0
/\ isDirty = FALSE
/\ pending = 0
/\ saved = 0

State 3: <edit line 8, col 9 to line 8, col 105 of module save>
/\ draft = 1
/\ isDirty = TRUE
/\ pending = 0
/\ saved = 0

State 4: <finishSave line 12, col 15 to line 12, col 111 of module save>
/\ draft = 1
/\ isDirty = FALSE
/\ pending = -1
/\ saved = 0

13 states generated, 12 distinct states found, 5 states left on queue.
The depth of the complete state graph search is 4.
```

`finishSave` clears `isDirty` after an edit it didn't save.

### Check a directory as a service

Not supported yet. The command takes one file, so concurrent calls and requests that finish in any order have no model yet; splitting a service step into separate actions as above works today.
