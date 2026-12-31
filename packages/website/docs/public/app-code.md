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

## Check a view model

A class with `@Observable` or `@Published` properties is checked as if the properties were stored plainly. Its trace shows `count`, and not `_count`. `didSet` and `willSet` run as in Swift. Telling observers about a change has no effect here, and neither does `withAnimation`, which runs its closure at once.

Save this as `Search.swift`.

```swift
import Observation

@MainActor
@Observable final class Search {
  private(set) var results: [Int] = []
  private(set) var isLoading = false

  func load() async {
    guard results.isEmpty else { return }
    isLoading = true
    await Task.yield()
    results.append(1)
    isLoading = false
  }
}

/// @always
@MainActor func hasNoDuplicates(_ search: Search) -> Bool {
  search.results.count <= 1
}
```

```shell
tla Search.swift
```

```text
Error: Invariant hasNoDuplicates is violated.
State 2: <load (call 1) starts>
State 3: <load (call 2) starts>
State 4: <load (call 1) resumes>
State 5: <load (call 2) resumes>
```

Two loads start before the first one ends, as when a view appears twice. Adding `!isLoading` to the guard fixes it.

- A rule for a class on the main actor needs `@MainActor` too.
- A view sets properties directly and gives the model its services. The checker doesn't, and a `NOT COVERED` line names those properties. To cover it, add a method to the rule file, such as `extension Search { func connect() { client = FakeClient() } }`.
- The checker starts from `static let shared` when the init is private.
- A function that subscribes with `sink`, `assign` or `withObservationTracking` is left out by name, because its closure can change the model. If the init subscribes, the check stops.
- A change of a `@Published` property in place, as with `inout`, works on a copy that is stored at the end, as in Combine.
- `UserDefaults` and `@AppStorage` are refused, because their values come from earlier runs.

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
