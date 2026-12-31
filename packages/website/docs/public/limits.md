# Limits

Read the action list, search bound and every `NOT COVERED` line. A pass applies only to the calls and inputs the checker tried.

## Search limits

- A synchronous check of a state type tries up to six calls by default. Change the bound with `-calls`.
- For synchronous global state, the checker first searches without a call bound. If it exceeds 10,000 distinct states, it retries the safety check with the call bound and reports that change.
- [Liveness](/temporal-properties) needs the full graph. The checker refuses an oversized search with `liveness requires a finite state graph, search exceeded 10000 distinct states`.
- `@symmetric` above a Swift enum with at least two cases and no associated values treats its cases as interchangeable. Use it only when renaming the cases preserves every call and rule. A check that singles out a case can miss a violation.
- `@view` marks one synchronous, nonthrowing Swift function whose return value determines when two states count as the same. Use it only for value state. Keep every distinction that affects a rule or a future call. Omitting one can hide a violation.
- `@constraint` limits which states the checker explores further. A constraint can exclude behavior where a rule fails. On a state type it can also take the states before and after a call, and then drops the calls where it returns false. The checker refuses a constraint that is false in every starting state.
- `@skipsCrashes` excludes calls that crash. A pass under this option cannot establish crash safety.

## String case conversion

`String.lowercased()` and `String.uppercased()` support printable ASCII, tabs and ordinary line breaks. The checker refuses other characters and CRLF pairs.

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
