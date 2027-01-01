# State and actions

For a rule that takes one state value, the parameter type identifies the state. In the [checkout example](/quickstart), the checker starts from `Checkout()` and tries `pay`, `finish` and `fail` in different orders.

## Starting states

The checker tries initializers it can call with the available sample values. It also starts from what a nonprivate function or a static property returns when that is a state, such as `static func demo() -> Checkout`. An enum starts from every case. If you wrote an initializer, the checker can leave out Swift's memberwise initializer. Read the coverage notes to see which initializers it used.

## Calls

For a struct, these nonprivate functions are candidate actions:

- its mutating methods
- functions that take the state `inout`, such as `func reset(_ checkout: inout Checkout)`
- functions that take a state and return the next one
- methods that change an object which the state holds, and the methods of an object that a nonprivate property gives to callers

A `NOT COVERED` line names each function that can change the state but can't be called, with the reason. The line after them counts what was called. A helper can still run as part of a call to another method. A guard that returns early can leave the state unchanged. A method can also return a value, such as a token, for use by later calls.

For [global state](/concepts), write a rule without parameters. Nonprivate top-level functions other than rules and their targets are candidate actions, and so is every other nonprivate declaration whose code can change a global variable or an object in one: methods of any type, computed properties, subscripts, inits, and setters with an observer. The checker makes the values and objects they are called on. Make helpers private if callers cannot invoke them directly.

A `NOT COVERED` line names what it can't call: a deinit, a generic method, a method of a protocol extension, an actor's synchronous method, a method of a class with subclasses, and a closure that callers can get. An async method that can't be called stops the check. Code outside that sets a nonprivate `var` itself isn't tried. Mark it `private(set)` when only your functions change it.

## Rules about several states

A file can have rules about several types and about global variables. Each state is checked on its own, as if its rules had a file of their own, and rules about plain values are too.

Save this as `Shop.swift`.

```swift
nonisolated(unsafe) var visits = 0
func visit() { if visits < 3 { visits += 1 } }
struct Cart {
  private(set) var items = 0
  init() {}
  mutating func add() { if items < 2 { items += 1; visit() } }
}
struct Till {
  private(set) var cash = 0
  init() {}
  mutating func pay() { if cash < 2 { cash += 1 } }
}
/// @always
func isSmall(_ cart: Cart) -> Bool { cart.items <= 2 }
/// @always
func isLow(_ till: Till) -> Bool { till.cash < 2 }
/// @always
func isCounted() -> Bool { visits >= 0 }
```

```shell
tla Shop.swift
```

```text
Checking the rules about Cart: isSmall
state: Cart
actions: Cart.add()
rules: isSmall
NOT COVERED by this result: other code that changes visits
search: every order of up to 6 calls
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.

Checking the rules about Till: isLow
state: Till
actions: Till.pay()
rules: isLow
search: every order of up to 6 calls
Error: Invariant isLow is violated.
3 states generated, 3 distinct states found, 0 states left on queue.

Checking the rules about global variables: isCounted
state: visits
actions: visit(), Cart.add()
rules: isCounted
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
9 states generated, 4 distinct states found, 0 states left on queue.
```

The command goes on after a check that fails, and exits with the status of the first one that did. The check of a type doesn't call the functions of another state, so a `NOT COVERED` line names each variable that other code can change. `-dump` and `--trace` need a file whose rules are about one state. Rules about plain values can be next to them.

## Overlapping calls

The checker keeps up to two calls of each async function in flight and runs synchronous calls between their steps. An `await` ends a step when other code can run there:

- when the call moves to another actor or runs code outside every actor
- at `Task.yield()` and `Task.sleep`
- at `MainActor.run`, before and after its closure, also when the caller is on the main actor
- at each read of a stream, also when a value is ready
- at the value of a task or an `async let`, also when it has finished
- at `next()` and at the end of a task group, also when the group is empty

An `await` of your own function on the same actor goes on in the same step until that function reaches one of these. A continuation that is resumed before its closure returns goes on too. Compiled Swift never let another call in at these two.

[Finding a race](/finding-a-race) has an example, and [Limits](/limits) lists what isn't checked.
