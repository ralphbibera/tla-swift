# Check your app code

Run `tla Checkout.swift CheckoutRules.swift` to check the original Swift code against a rule in a separate file. You need a Swift 6 toolchain with `swiftc` on your PATH. Keep the rule file outside your app target. The [quickstart](/quickstart) has both files.

Choose a state type and write a top-level function that accepts it and returns `Bool`. Put `/// @always` above the function. For example, this rule allows failed payments and retries but forbids a second charge.

```swift
/// @always
func chargesOnce(_ checkout: Checkout) -> Bool {
  checkout.charges <= 1
}
```

## Check what ran

From the repository root, run the bundled example. These lines show the scope of the check and the failure.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
state: Checkout
actions: Checkout.pay(), Checkout.finish(), Checkout.fail(_:)
rules: chargesOnce
NOT COVERED by this result: code in the module that calls Checkout.init(step:charges:error:)
tla-swift calls 4 of the 5 functions that can make or change Checkout: the lines above say why it calls none of the others
search: every order of up to 6 calls
Error: Invariant chargesOnce is violated.
```

The checker calls the nonprivate mutating methods of `Checkout`. This run starts with the default initializer. Code that calls the initializer listed under `NOT COVERED` can create other states.

For a Swift package, pass a file in the target and the rule file. The checker uses the package build settings. Check the actions list for the methods you intended to test.

## Change the search

From the repository root, try a shorter search.

```shell
tla -calls 2 examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
search: every order of up to 2 calls
Model checking completed. No error has been found.
9 states generated, 2 distinct states found, 0 states left on queue.
```

The second charge takes four calls. A two-call search misses it. Read [Types and bounds](/types-and-bounds) before interpreting a pass.

Add `/// @public` above the rule to restrict calls to public methods. The checker reports methods it cannot translate. Read every `NOT COVERED` line, even when the command exits successfully.
