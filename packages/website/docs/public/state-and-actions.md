# State and actions

For a rule that takes one state value, the parameter type identifies the state. In the [checkout example](/quickstart), the checker starts from `Checkout()` and tries `pay`, `finish` and `fail` in different orders.

## Starting states

The checker tries initializers it can call with the available sample values. If you wrote an initializer, the checker can leave out Swift's memberwise initializer. Read the coverage notes to see which initializers it used.

## Calls

For a struct, nonprivate mutating methods are candidate actions. A helper can still run as part of a call to another method. A guard that returns early can leave the state unchanged. A method can also return a value, such as a token, for use by later calls.

For [global state](/concepts), write a rule without parameters. Nonprivate top-level functions other than rules and their targets are candidate actions. Make helpers private if callers cannot invoke them directly.

## Overlapping calls

For supported asynchronous calls, the checker can keep up to two calls in flight and switch at an `await`. Check the search notes to see whether this happened. For a model with explicit read and write steps, see [Finding a race](/finding-a-race).
