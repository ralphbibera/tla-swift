# Concepts

A **state** records the values the checker tracks. An **action** is a call that can change them. A **rule** describes what should hold.

## A counter with four states

This example uses a global variable. The actions change `count` by one and stop at zero and three. Each `@always` rule is an **invariant** checked in every reachable state.

Save this as `Counter.swift`.

```swift
var count: Int = 0

/// @always
func nonNegative() -> Bool { return count >= 0 }

/// @always
func atMostThree() -> Bool { return count <= 3 }

func increment() {
  if count >= 3 { return }
  count += 1
}

func decrement() {
  if count <= 0 { return }
  count -= 1
}
```

```shell
tla Counter.swift
```

```text
state: count
actions: increment(), decrement()
rules: nonNegative, atMostThree
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
9 states generated, 4 distinct states found, 0 states left on queue.
```

The checker generated nine states because several calls led to states it had already seen. Only four were distinct. The search finished without a call bound.

A failing check prints a [trace](/reading-a-failure). A [temporal rule](/temporal-properties) can also fail when a run stays in one state forever.
