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
