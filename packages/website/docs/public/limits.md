# Limits

Read the action list, search bound and every `NOT COVERED` line. A pass applies only to the calls and inputs the checker tried.

## Search limits

- A synchronous check of a state type tries up to six calls by default. Change the bound with `-calls`.
- For synchronous global state, the checker first searches without a call bound. If it exceeds 10,000 distinct states, it retries the safety check with the call bound and reports that change.
- A program with async calls is searched with up to two calls of each async function at once and up to six calls in all. `-calls N` changes this to `N` at once and `3 * N` in all. When this search makes more than 10,000 calls, it starts again and tries only -1, 0 and 2 for an `Int`, and a few samples of other values. If that is still too much, it tries 0 and 2 and up to four calls in all. The output says what was tried. A bound that you set with `-calls`, `@range` or `@values` is kept. A rule such as "at most 2 inside" needs `-calls 3` when only one function enters.
- [Liveness](/temporal-properties) needs the full graph. The checker refuses an oversized search with `liveness requires a finite state graph, search exceeded 10000 distinct states`.
- The count of distinct states leaves out the states after the last allowed call and those that a `@constraint` excludes, as in TLC. The rules are checked in them too. A struct with one action that inserts one of three values reports 1093 states generated and 364 distinct: the 729 states after the sixth call are checked but not counted.
- `@symmetric` above a Swift enum with at least two cases and no associated values treats its cases as interchangeable. Use it only when renaming the cases preserves every call and rule. A check that singles out a case can miss a violation.
- `@view` marks one nonthrowing Swift function whose return value stands for the state when the checker compares two states. For a class or an actor it stands for the properties of the checked object. It counts only while no call and no task runs, because one that waits can still read what the view leaves out. Other objects always tell two states apart. Keep every property that affects a rule or a later call. Omitting one can hide a violation. A view that returns an object is refused, and so is one beside a [rule about the future](/temporal-properties) when the state has objects or async calls.
- `@constraint` limits which states the checker explores further. A constraint can exclude behavior where a rule fails, so the output lists it apart from the rules, with a warning. On a state type it can also take the states before and after a call, and then drops the calls where it returns false. The checker refuses a constraint that is false in every starting state. A constraint without parameters can read global and static variables next to rules about a type.
- `@skipsCrashes` excludes calls that crash. A pass under this option cannot establish crash safety.

## Classes that inherit

A state can be a class that inherits from other classes, or that has subclasses. The check then starts with an object of each class, and each call runs the override of that class. These parts are refused or named in a `NOT COVERED` line:

- a superclass that is generic and has stored properties
- calls of a method such as `add(a:)` next to `add(b:)` with the same types, because the compiler's output doesn't say which one is called
- calls of a generic method that a subclass overrides, when the compiler doesn't know the class
- an override that takes or returns a class where the method has an optional one
- `+=` and other changes in place of a property that a subclass overrides, when the compiler doesn't know the class
- a function that can replace the object through `inout`, and a convenience init that a subclass inherits

## Crashes

- The checker calls functions that only read a state with up to about 100 combinations of values, and a `NOT COVERED` line says when it left some out. A function without state gets up to 2,500.
- With a rule about a type, the check calls the functions that take this type. It doesn't look at other functions in the file. Run `tla` on the file without the rules to check those.
- A function that recurses without an end is named in a `NOT COVERED` line, although Swift would run out of stack.
- One slow function can slow the whole search. A rule or a function that changes state makes the search use a slower engine when it calls `sorted(by:)`, for example. A function that only reads state doesn't.
- A run stops at the first crash. A crash that you accept hides the next one until you state it as a `precondition`.

## Async code

The checker supports actors, `@MainActor` classes, functions and variables, `async let`, `Task { }`, `Task.detached`, `MainActor.run`, `Task.yield()`, `Task.sleep`, `try await`, and cancellation with `Task.cancel()`, `Task.isCancelled` and `Task.checkCancellation()`, and `withTaskGroup` and `withThrowingTaskGroup`, checked and unsafe continuations, and `AsyncStream` and `AsyncThrowingStream`. Each of these can let other calls run, also when nothing has to wait. [Overlapping calls](/state-and-actions#overlapping-calls) has the rule. These cases are not covered or are refused:

- Code outside an actor can run in parallel with itself between two `await`s. The checker runs that code as one step, so it misses races on single reads and writes. A `NOT COVERED` line names the functions.
- Two actors, or an actor and the main actor, can use one object or one global variable at the same time, such as a class that is `@unchecked Sendable` or a `nonisolated(unsafe)` variable. The checker runs each of them as one step there too, and misses races between them. The same `NOT COVERED` line names the functions. Memory that two actors share through an unsafe pointer is missed too, and no line says so.
- A synchronous class that uses `NSLock` or the `Mutex` of `Synchronization` is checked one call at a time. A `NOT COVERED` line says that lost updates between overlapping calls are missed. In a program with async calls, the line says that threads can overlap between two `await`s. Taking an `NSLock` that is already held stops the check, because it blocks the thread. A `withLock` inside a `withLock` of the same `Mutex` is a crash. `withLockIfAvailable` always gets a free lock, and a `NOT COVERED` line says so. Other locks are refused.
- A cancelled `Task.sleep` can throw or still end normally, because the two can race. Only `async let` and group children inherit cancellation. Code outside that cancels a task while it calls your function isn't tried, and `isCancelled` of a stored task is refused.
- A cancellation that arrives between two checks with no `await` between them is missed. A `NOT COVERED` line names the functions, such as a loop that checks `Task.isCancelled` each time.
- A weak reference never becomes `nil`, because the checker doesn't free objects.
- Library code that waits, such as `URLSession`, is refused. Call it through a protocol, and check the program with a fake that conforms to the protocol. The checker lets other calls run while a fake outside an actor is awaited, even when the fake returns at once.
- `next()` of a task group can return any finished child. A group whose body changes a variable from outside the group is refused, and so is a discarding group.
- Resuming a continuation twice counts as a crash. The rule `ContinuationsAreResumed` fails when a call waits for a continuation that the program has dropped. It doesn't report one that the program still holds and never resumes.
- A stream keeps up to 10 values that wait, and the check stops at the next one. A stream that drops values with `bufferingNewest` or `bufferingOldest`, `onTermination` and `AsyncStream(unfolding:)` are refused.
- When two senders on different actors each send several values to one stream without an `await` between them, the values can mix in more ways than the checker tries. A `NOT COVERED` line names the functions.
- Recursive async functions are refused.
- A rule can await a property, a method or an async function that only reads. One that waits, starts a task or changes state is refused by name, and so is one that awaits a closure or a function of a protocol.

Rules about the future work with async calls when the state is finite. A call or a task that has started goes on when it can. Nothing makes a call start, unless its function has `@fair`. The search has no call bound, so a counter that only grows is refused.

An async function is never left out. If the checker can't try values for its parameters, it refuses the program, because a call that is missing could hide a violation.

## Text

The checker reads text as Swift does, in any language. A `Character` is what a reader sees as one, such as `é`, `👩‍👩‍👧` or a line break `\r\n`. Two spellings of `é` are equal, also in a set or as a key. Joining `"e"` and `"\u{301}"` gives one `Character`.

Versions of Swift use different versions of Unicode, and a check must not depend on yours. The checker models only what Swift 6.0 with Unicode 15.0 and Swift 6.4 with Unicode 17.0 do alike. It stops and names the character in these cases:

- The character is newer than Unicode 15.0.
- Both versions divide the text differently. This needs an invisible joiner next to some symbols, or a Devanagari, Bengali, Gujarati, Oriya, Telugu or Malayalam virama next to a letter of another Indic script or a few rare marks. Emoji, flags and ordinary words are fine.
- The program reads `utf8` and has text that isn't in composed form, such as `"e\u{301}"`, because equal strings have different bytes.
- The character equals another one that Swift treats differently, such as the Kelvin sign and K.

These work, and what follows says what is refused:

- `lowercased()`, `uppercased()`, `split(separator:)`, `joined(separator:)`, `prefix`, `suffix`, `String.Index` and `Character` properties such as `isLetter` work.
- `components(separatedBy:)`, `replacingOccurrences(of:with:)`, `range(of:)`, `trimmingCharacters(in:)` and `contains` from Foundation work on ASCII text and are refused by name for other text. Search options and ranges are refused.
- `CharacterSet` supports `whitespaces`, `newlines`, `whitespacesAndNewlines`, `letters`, `decimalDigits`, `alphanumerics`, `uppercaseLetters`, `lowercaseLetters`, `init(charactersIn:)` and `inverted`.
- `localizedCaseInsensitiveContains` is refused when it looks for the letter i, because the answer depends on the language of the device.
- The indices of a `Substring` are refused. Make a `String` from it first.
- `prefix`, `suffix`, `dropFirst` and `dropLast` of a reversed `String`, and its indices, are refused. Make an `Array` from it first.
- `String(format:)` is the one of Foundation, for `%d`, `%i`, `%u`, `%x`, `%X`, `%o`, `%f`, `%e`, `%g`, `%@` with a `String`, and `%%`, with flags, a width and a precision. Refused are `%s`, `%c`, `%p`, `%*d` and positions such as `%1$d`, an argument of another type than its format, fewer arguments than formats, a NaN, a width or precision for text outside ASCII, the character U+FEFF, and calls with a locale.
- `capitalized` and printing an array or an enum case with values are refused.
- `utf8.count`, the bytes in `utf8` and indexes into it work, also on the `String` itself, where an index can be inside a Character, as between the two bytes of CRLF. An index from a `String` can be used on another text, or after a change. Where it is inside a character of that text, or the Character there has another length, Swift can read a part of a character, and the check refuses it. An index from `utf8` works on any text. Outside ASCII, an array or a set that compares its indexes is refused.
- A program that uses indexes or `utf8` needs its text in Unicode's composed form, as in `\u{E9}` and not `e\u{301}`. Other text is refused, and so is a part of `utf8` that starts or ends inside a character. `String(decoding:as:)` works for ASCII. `distance`, `firstIndex(of:)` and a limit in `index(_:offsetBy:limitedBy:)` are refused on `utf8`. `unicodeScalars` and `utf16` are refused.
- `tla tlapm` and `tla same` refuse text outside ASCII.

## Numbers in text

`Int(_:)`, `Int(_:radix:)` and the other integer types read text as Swift does. `UInt` values above `Int.max` are refused. `Double(_:)` and `Float(_:)` read what Swift reads, such as `"0.1"`, `"1e-3"`, `"0x10"` and `"inf"`.

## Floating-point numbers

`Double`, `Float`, `CGFloat` and `Date` are computed by the processor, so `0.1 + 0.2` gives `0.30000000000000004` as in the compiled program. The trace shows a number as the shortest text that reads back as the same number. Three things are refused:

- The text, the sign and the bits of a NaN, which differ between processors.
- A set, a dictionary key or an equal array that holds a NaN or a negative zero.
- A conversion to `UInt` of a number that `UInt` can't hold, and to `Int` of one that `Int` can't hold. Swift traps there.

`sin`, `pow` and the like come from the system where you check, and can differ in the last digit elsewhere. Only TLA⁺ checkers from this package can run a module that uses floating-point numbers.

## Sequences of your own

`Array(_:)`, `+=`, `append(contentsOf:)`, `Set(_:)`, `formUnion(_:)`, `union(_:)` and `sorted()` take every element of a struct or class that conforms to `Sequence`. A collection needs `Int` indices that count up by one. These are refused:

- a type that writes its own `underestimatedCount`, or a collection that writes its own `count` or `makeIterator()`
- `AnyIterator` and `AnySequence`, and a generic collection
- an iterator that reads the variable that its elements are added to, because Swift stops there

## Views of a collection

`enumerated()`, `reversed()`, `zip`, `joined()`, `stride`, `repeatElement`, ranges and slices can be gone over, and given to `Array(_:)`, `map`, `filter`, `contains`, `reduce` and the like. Slices can be joined, as in `items[1...] + items[..<1]`. These are refused by name:

- `lazy` with `map`, `filter`, `prefix(while:)` or `drop(while:)`
- `joined(separator:)` of arrays, `sequence(first:next:)`, a `stride` over `Double`, and `zip` with a range without an end
- most parts and indices of `enumerated()`, of a closed range and of a `Set`. Make an `Array` first
- changes inside a slice, such as `slice[1] = 0`, `slice.sort()` and `slice.insert(_:at:)`. Adding to its end works

## Sets and dictionaries

Swift picks the order of a set or dictionary anew in every run. A loop, `map`, `forEach`, `first` or `Array(_:)` over one is checked in every order of up to 3 elements, and in 6 of the orders of more. The trace shows the order as `SilOrder`, and a `NOT COVERED` line names the orders that were not tried. Such a loop is refused in async code, in rules about the future, in contracts and with `-checkDeadlock`.

These calls do not try orders:

- `filter`, `mapValues`, `compactMapValues`, `merge`, `Dictionary(grouping:by:)`, `contains(where:)` and `allSatisfy` never depend on one.
- `reduce` takes at most 6 elements, when every order gives the same result.
- `sorted(by:)`, `min(by:)`, `max(by:)` and `first(where:)` work when only one answer is possible.

For those, the check stops when the answer depends on the order. Here two entries tie.

Save this as `Poll.swift`.

```swift
struct Poll {
  var votes = ["a": 0, "b": 0]
  var winner: String?
  mutating func vote(_ name: String) { votes[name, default: 0] += 1 }
  mutating func close() { winner = votes.max { $0.value < $1.value }?.key }
}
/// @always
func isKnown(_ poll: Poll) -> Bool { poll.winner == nil || poll.votes[poll.winner!] != nil }
```

```shell
tla Poll.swift
```

```text
Error: The first argument of Assert evaluated to FALSE; the second argument was:
"tla-swift can't model which of several elements of a set or dictionary comes first"
```

This command exits with status 255.

### Keys with an == of their own

Elements and keys can be structs, enums and classes that write `==` and `hash(into:)` themselves. As in Swift, a collection keeps the first of two equal keys. These are refused:

- an `==` or a hash that reads a `var` of an object or a global variable, because a collection loses a key that changes
- equal keys that hash different values, and an `==` that isn't symmetric or holds for two different keys at once
- `merge`, `Dictionary(grouping:by:)`, `symmetricDifference`, `==` of arrays and dictionaries, and `update(with:)` when it replaces an equal element

## Closures

A closure that sorts, compares, merges or groups elements, or that runs over a set or dictionary, can't throw or change anything outside it. The check stops if it does. `sort(by:)` also stops when the closure is not a strict order, such as `$0 >= $1` with equal elements.

Swift also stops when two accesses to one variable or property overlap and one of them changes it, as in `items.sort { items.count > 0 && $0 < $1 }` on a class. The checker names such a function in a `NOT COVERED` line instead of checking it. This covers properties of classes and actors, global variables and captured variables, for `inout` arguments, mutating methods, `withUnsafeMutableBufferPointer` and accessors. Some correct functions are named too, because the checker doesn't compare the objects or ask whether the closure runs. A release build can leave out a check that a debug build makes, and the checker follows the debug build. When two `inout` arguments are one property of the same object, the check stops with `overlapping accesses`.

## Key paths

A key path can lead through objects, computed properties and tuples, and through optionals with `?` and `!`. It can be a function, as in `tabs.map(\.id)`, a `let` or an argument. These are refused:

- a subscript in a key path, such as `\.items[0]`
- setting a value through a key path
- `appending(path:)`, `PartialKeyPath` and `AnyKeyPath`
- a key path that leads through an object or a computed property and is kept in a property or a `var`

## Arguments

A caller can pass more than the checker tries. It makes closures, objects and types that conform to a protocol, as [Types and bounds](/types-and-bounds) describes, and leaves out a function when it can't make one of its arguments.

Save this as `Refused.swift`.

```swift
var total = 0
func add(_ x: Int) { if x > 0, total < 9 { total += x } }
func order(_ isBefore: (Int, Int) -> Bool) { total = [2, 1].sorted(by: isBefore)[0] }
func run(_ steps: [() -> Int]) { total = steps.count }
/// @always
func fits() -> Bool { total < 12 }
```

```shell
tla Refused.swift
```

```text
actions: add(_:)
NOT COVERED by this result: order(_:): an order that code outside passes in is not translated yet
NOT COVERED by this result: run(_:) takes a Array<() -> Int>, and tla-swift doesn't know which values to try: a closure inside Array is not translated yet
tla-swift calls 1 of the 3 functions that can change the state: the lines above say why it calls none of the others
```

The command exits with status 0, but it says nothing about `order` and `run`. To check one, call it from a function that takes values the checker can make.

## Types and system versions

- `type(of:)`, `T.self == U.self`, `ObjectIdentifier` and `String(describing: T.self)` compare and name types. The type of an `AnyObject` and of an object of a generic class are refused, and so is the name of a generic type.
- `#available` takes the branch that runs on the system where you check. A `NOT COVERED` line says that the other branch was not checked.
- `CGRect` supports its edges, size, `contains(_:)`, `insetBy(dx:dy:)`, `offsetBy(dx:dy:)`, `union(_:)`, `intersection(_:)`, `integral` and `null`.

## Unsupported calls

A function that starts with an unsupported call is left out, as below. When the call is behind a condition, the search goes on until a call reaches it. Then it starts again without that function, and prints the reason in a line that starts with `tla-swift starts again`.

If an action cannot be translated, the checker may leave it out. Here the only action uses an unsupported library function, so the command exits with status 255.

Save this as `Unsupported.swift`.

```swift
import Foundation
var text = "a"
func step() { text = text.capitalized }
/// @always
func ok() -> Bool { !text.isEmpty }
```

```shell
tla Unsupported.swift
```

```text
TlaError: tla-swift can't check this: no function that changes the state can be called: step(): the library function StringProtocol.capitalized.getter is not described in TLA+ yet
```

## Specifications

A model that stands apart from the code is written in TLA+ (see [Checking TLA+](/checking-tla)) or as a second Swift program that `@refines` compares with the code (see [Separate models](/separate-models)). tla-ts can also read a whole TLA+ specification written in its host language, with operators for actions, unbounded quantifiers and values that only the check tracks. tla-swift has no such form for Swift yet.

## Unknown tags

A misspelled tag also stops the check.

Save this as `Typo.swift`.

```swift
var stage = 0
/// @fiar
func advance() { if stage < 3 { stage += 1 } }
/// @eventually
func finishes() -> Bool { stage == 3 }
```

```shell
tla Typo.swift
```

```text
TlaError: tla-swift can't check this: unknown tag @fiar
```

See [Invariants](/invariants) for a missing tag and [Proving](/proving) for restrictions specific to proofs.
