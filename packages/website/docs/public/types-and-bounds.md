# Types and bounds

The checker tries a fixed list of values for each parameter of an action. It takes the list from the type.

| Type | Values |
| --- | --- |
| `Bool` | Both |
| `Int` and other signed integers | −3 through 3 |
| `UInt` and other unsigned integers | 0 through 3 |
| `Double`, `Float`, `CGFloat`, `Date` | −1, 0, 0.5 and 1 |
| `String` | `""`, `"a"` and the short literals in the checked code |
| An enum | Every case, with every payload from this table |
| `T?` | `nil` and every value of `T` |
| A struct or a tuple | Every combination of its parts. A struct that has an init of its own takes what that init makes of every combination |
| `[T]` | Every array of up to 3 elements |
| `Set<T>`, `[K: V]` | Every set of the elements, and every dictionary from some of the keys |

A range on an argument does not restrict the values stored in state.

## When there are too many values

The checker tries fewer values when a type has more than 500 of them, or when a call has more than 2,500 combinations. Each part or argument then takes every value once while the others take a few. Integers keep 0 among those few. For an array, every element is tried on its own, and longer arrays use a few elements.

A search that needs more than 10,000 calls starts again with shorter arrays and with only −1, 0 and 2 for an integer inside another value. If that search needs more than 10,000 calls too, the checker tries a few samples of each argument that is made of parts.

A `NOT COVERED` line names each function that got fewer values. Save this as `Mix.swift`.

```swift
var out = 0
func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int) { out = a == 3 ? 1 : 0 }
/// @always
func small() -> Bool { out < 2 }
```

```shell
tla Mix.swift
```

```text
NOT COVERED by this result: other values of mix(_:_:_:_:_:), tried with one argument at a time outside -1, 0 and 2 while the others are 3 samples
```

To try the values that matter to you, bound the arguments.

## Choose the arguments

Write bounds in doc comments above the action. An unnamed bound applies to matching parameters. A named bound overrides it for that parameter.

Save this as `Bounds.swift`.

```swift
var n = 0
/// @range(5...6)
/// @values(y: 8, 9)
func store(_ x: Int, _ y: Int) { n = x * 10 + y }
/// @always
func fits() -> Bool { n < 70 }
```

```shell
tla Bounds.swift
```

```text
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
21 states generated, 5 distinct states found, 0 states left on queue.
```

The four pairs produce 58, 59, 68 and 69. Zero is the initial state.

| Tag | Meaning |
| --- | --- |
| `@range(5...6)` | Include both endpoints. Use `5..<7` for an exclusive upper bound. |
| `@values(y: 8, 9)` | Try only 8 and 9 for `y`. String parameters take quoted strings. |
| `@maxLength(3)` | Try arrays, sets or dictionaries with up to three elements or entries. |

Integer bounds must fit the parameter type and signed 32-bit limits. A range can contain at most 1,000,000 integers. Collection length limits run from 0 through 16. Large domains can make a check expensive.
