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

For [global state](/concepts), write a rule without parameters. Nonprivate top-level functions other than rules and their targets are candidate actions, and so are nonprivate static functions that use a global variable. Make helpers private if callers cannot invoke them directly.

## Overlapping calls

For supported asynchronous calls, the checker can keep up to two calls in flight and switch at an `await`. Check the search notes to see whether this happened. For a model with explicit read and write steps, see [Finding a race](/finding-a-race).
