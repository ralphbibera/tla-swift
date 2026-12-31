# Limits

Read the action list, search bound and every `NOT COVERED` line. A pass applies only to the calls and inputs the checker tried.

## Search limits

- A synchronous check of a state type tries up to six calls by default. Change the bound with `-calls`.
- For synchronous global state, the checker first searches without a call bound. If it exceeds 10,000 distinct states, it retries the safety check with the call bound and reports that change.
- [Liveness](/temporal-properties) needs the full graph. The checker refuses an oversized search with `liveness requires a finite state graph, search exceeded 10000 distinct states`.
- `@symmetric` above a Swift enum with at least two cases and no associated values treats its cases as interchangeable. Use it only when renaming the cases preserves every call and rule. A check that singles out a case can miss a violation.
- `@view` marks one synchronous, nonthrowing Swift function whose return value determines when two states count as the same. Use it only for value state. Keep every distinction that affects a rule or a future call. Omitting one can hide a violation.
- `@constraint` limits which states the checker explores further. A constraint can exclude behavior where a rule fails, so the output lists it apart from the rules, with a warning. On a state type it can also take the states before and after a call, and then drops the calls where it returns false. The checker refuses a constraint that is false in every starting state.
- `@skipsCrashes` excludes calls that crash. A pass under this option cannot establish crash safety.

## Text

The checker models text made of printable ASCII, tabs and ordinary line breaks. It stops at other characters, and at CRLF pairs when a call counts, compares or cuts characters.

- `lowercased()`, `uppercased()`, `split(separator:)`, `joined(separator:)`, `prefix`, `suffix`, `String.Index` and `Character` properties such as `isLetter` work on that text.
- `components(separatedBy:)`, `replacingOccurrences(of:with:)`, `range(of:)`, `trimmingCharacters(in:)` and `contains` from Foundation work too. Search options and ranges are refused.
- `CharacterSet` supports `whitespaces`, `newlines`, `whitespacesAndNewlines`, `letters`, `decimalDigits`, `alphanumerics`, `uppercaseLetters`, `lowercaseLetters`, `init(charactersIn:)` and `inverted`.
- `localizedCaseInsensitiveContains` is refused when it looks for the letter i, because the answer depends on the language of the device.
- The indices of a `Substring` are refused. Make a `String` from it first.
- `String(format:)`, `capitalized`, and printing a `Double` or an array are refused.

## Numbers in text

`Int(_:)`, `Int(_:radix:)` and the other integer types read text as Swift does. `UInt` values above `Int.max` are refused. `Double(_:)` reads decimal numbers that are a whole number of 1/1024, such as `"1.25"`. It refuses `"0.1"`, exponents, hexadecimal numbers, `"inf"` and `"nan"`.

## Sets and dictionaries

Swift picks the order of a set or dictionary anew in every run, so a loop over one is refused. Sort it first. These calls work without an order:

- `filter`, `mapValues`, `compactMapValues`, `merge`, `Dictionary(grouping:by:)`, `contains(where:)` and `allSatisfy`.
- `reduce` over at most 6 elements, when every order gives the same result.
- `sorted(by:)`, `min(by:)`, `max(by:)` and `first(where:)`, when only one answer is possible.

The check stops when the answer depends on the order. Here two entries tie.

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

This command exits with status 14.

## Closures

A closure that sorts, compares, merges or groups elements, or that runs over a set or dictionary, can't throw or change anything outside it. The check stops if it does. `sort(by:)` also stops when the closure is not a strict order, such as `$0 >= $1` with equal elements.

## Unsupported calls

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
