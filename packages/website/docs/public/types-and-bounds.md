# Types and bounds

The checker tries sample arguments for each action. For a single `Int` it normally tries −3 through 3. For `UInt` it tries 0 through 3. It tries both Boolean values. For strings it uses the empty string, `"a"` and selected program literals.

Compound values and calls with many parameters can use smaller samples. A range on an argument does not restrict the values stored in state.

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
search: all reachable states, without a call bound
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
