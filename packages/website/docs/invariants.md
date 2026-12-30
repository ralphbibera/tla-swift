# Invariants and checks

Put `/// @always` above a top-level function that returns `Bool`. Write the rule so it only reads state.

- With one state parameter, check the initial state and every reached state.
- With two parameters of the same state type, compare the state before and after a call.
- With no parameters, read global state.

A false invariant produces a [trace](/reading-a-failure) and exit status 12. A Boolean return type alone does not declare a rule.

Save this as `NoTag.swift`.

```swift
var n = 0
func step() { n += 1 }
func ok() -> Bool { n >= 0 }
```

```shell
tla NoTag.swift
```

```text
TlaError: tla-swift can't check this: no rule to check: put /// @always above a function that returns Bool
```

## Avoid side effects

The checker currently accepts this rule even though it changes `count`.

Save this as `mut.swift`.

```swift
var count: Int = 0
func increment() { if count < 2 { count += 1 } }
/// @always
func small() -> Bool { count = 0; return true }
```

```shell
tla mut.swift
```

```text
search: all reachable states, without a call bound
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
```

This is a checker limitation. The rule overwrites the value it should inspect and returns `true` unconditionally. The pass gives no evidence that the counter stays small.
