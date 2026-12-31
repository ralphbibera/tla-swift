# Types and bounds

The checker tries a fixed list of values for each parameter of an action. It takes the list from the type.

| Type | Values |
| --- | --- |
| `Bool` | Both |
| `Int`, `Int32`, `Int64` | −3 through 3 |
| `UInt`, `UInt32`, `UInt64` | 0 through 3 |
| `Int8`, `Int16`, `UInt8`, `UInt16` | The same, and the smallest and largest value of the type |
| `Double`, `Float`, `CGFloat`, `Date` | −1, 0, 0.5 and 1 |
| `String` | `""`, `"a"` and the short literals in the checked code |
| An enum | Every case, with every payload from this table |
| `T?` | `nil` and every value of `T` |
| A struct or a tuple | Every combination of its parts. A struct that has inits takes what each of them makes of every combination |
| A closure | Tables of its first argument. See [Closures](#closures) |
| A final class | New objects, and objects that earlier calls took. See [Objects](#objects) |
| `any P`, `some P`, `T: P` | Each type of the program that conforms. See [Protocols](#protocols) |
| `[T]` | Every array of up to 3 elements |
| `Set<T>`, `[K: V]` | Every set of the elements, and every dictionary from some of the keys |

A range on an argument does not restrict the values stored in state.

A trace shows an unsigned number in the upper half of its type as the signed number with the same bits, so 255 in a `UInt8` is `-1`.

## Closures

A closure that a caller passes in becomes a table from its first argument to its result. For an argument that the table doesn't list, it returns the result of one that it does list. A predicate over an `Int` takes every table. For a result with more values, the tables use a few of them, and closures that always return the same value cover the rest.

A closure that can throw also throws, either each error of the declared type or an error that the code doesn't know. A closure with one `inout` parameter sets it to a value from the table. A stored closure is called later like any other.

Save this as `Gate.swift`.

```swift
var isOpen = false
func enter(_ work: () throws -> Void) rethrows {
  isOpen = true
  try work()
  isOpen = false
}
/// @always
func isShut() -> Bool { !isOpen }
```

```shell
tla Gate.swift
```

```text
NOT COVERED by this result: other values of enter(_:), tried with () throws -> () as closures that change nothing, or throw
State 2: <enter([constant |-> [t |-> "failure", v |-> [t |-> "another error", v |-> 0]]]) line 60, col 3 to line 61, col 16 of module Program>
```

The gate stays open after an error. `defer { isOpen = false }` fixes it.

These closures change nothing, so the check doesn't find a bug that needs a closure to call back into your code. An `async` closure waits once before it returns or throws, so other calls can run in between. A closure inside an array and one that orders elements for `sort(by:)` are refused by name.

## Objects

For a parameter whose type is a final class, the checker calls each init of the class. It also passes:

- an object that an earlier call took or returned
- an object that code outside can read from the state, but not one in a `private` property
- the same object for two parameters

Save this as `Transfer.swift`.

```swift
final class Account {
  private(set) var balance = 5
  init() {}
  func set(_ amount: Int) { balance = amount }
}
var lost = 0
func transfer(_ from: Account, _ to: Account) {
  let (a, b) = (from.balance, to.balance)
  guard a > 0 else { return }
  from.set(a - 1)
  to.set(b + 1)
  lost = a + b - from.balance - to.balance
}
/// @always
func keepsMoney() -> Bool { lost == 0 }
```

```shell
tla Transfer.swift
```

```text
NOT COVERED by this result: other values of transfer(_:_:), tried with Account as one of up to 3 new objects, or one of the first 4 that earlier calls took or returned, which only these calls change
State 2: <transfer([made |-> "Account.init()", of |-> <<>>],[argument |-> 1]) line 111, col 3 to line 118, col 97 of module Program>
```

`made` names the init and `of` lists its arguments. `[argument |-> 1]` is the object of the first argument, and `[known |-> 1]` is the first object that an earlier call left behind. Here one account is both sender and receiver.

A struct that holds an object and an optional object work too. An object inside an array or an enum, a class with a superclass or subclasses in the program, a generic class and an actor are refused by name. So is an object in a program with async calls, `@refines` or `@view`, and in a function with a `@contract`.

## Protocols

For `any P`, `some P` and a generic parameter `T: P`, the checker tries each type of the program that conforms to `P`. A type without a constraint is tried as `Int`, and one with only protocols of the library, such as `Equatable`, as `Int` and as one type of the program. A function is refused by name when no type conforms, or when its `where` clause asks for more than conformances.

Save this as `Shapes.swift`.

```swift
protocol Shape { var area: Int { get } }
struct Square: Shape { let side: Int; var area: Int { side * side } }
struct Strip: Shape { let length: Int; var area: Int { length } }
struct Plan {
  private(set) var area = 0
  init() {}
  mutating func add(_ shape: some Shape) { area = shape.area }
}
/// @always
func isPositive(_ plan: Plan) -> Bool { plan.area >= 0 }
```

```shell
tla Shapes.swift
```

```text
actions: Plan.add(_:) with Square, Plan.add(_:) with Strip
NOT COVERED by this result: Plan.add<A>(_:) with other types than Square or Strip
State 2: <add_Strip([length |-> -3]) line 130, col 3 to line 131, col 21 of module Program>
```

## Setters

The checker calls a setter that has code of its own, such as one of a computed property or a subscript, with these values. For a subscript it tries indices too, and a long search tries only a few of each. It sets a stored property only when the property is `public` and the state is a struct or an enum. A `NOT COVERED` line names the others.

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

Write bounds in doc comments above the action, or above an init of the type that the rules take. An unnamed bound applies to matching parameters. A named bound overrides it for that parameter.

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
