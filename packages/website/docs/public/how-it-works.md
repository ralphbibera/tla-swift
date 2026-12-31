# How it works

The Swift compiler (`swiftc`) compiles your code and rules together to Swift Intermediate Language (SIL). The compiler resolves types and overloads before translation.

TLA-swift reads SIL instructions and translates basic blocks into TLA+ operators. The generated module describes initial states, possible calls and rules. Its configuration tells the checker which properties to test.

The Swift checker starts at the initial states and explores successors. It records distinct states so that a repeated state need not be expanded again. For temporal rules it also checks the graph for runs that violate the property.

## Inspect the generated files

Run this from the repository root.

```shell
tla sil -out generated examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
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

The command writes `Program.tla`, `Program.cfg` and `SwiftLibrary.tla` in `generated`. The positions that an error lists refer to `Program.tla`. Compiler versions can change those line numbers.
