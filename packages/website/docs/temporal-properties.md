# Temporal properties and fairness

A Boolean function with no parameters can be an invariant or a temporal property. Use a doc tag to say which one:

| Doc tag | Meaning in the generated module |
| --- | --- |
| `/// @always` | An invariant, checked in every state |
| `/// @eventually` | `<> p`: the condition is true at some point in every behavior |
| `/// @alwaysEventually` | `[]<> p`: from every point, the condition is true again at some later point |
| `/// @eventuallyAlways` | `<>[] p`: the condition becomes permanently true |
| `/// @fair` on an action | Weak fairness for that action |
| `/// @strongFair` on an action | Strong fairness for that action |

Each function takes one property tag, and the predicate must return `Bool`. A function tagged with a temporal property becomes a `PROPERTY` entry in the generated configuration instead of an `INVARIANT`. A passing temporal check exits 0; a violated temporal property prints a counterexample and exits 13.

Liveness properties range over complete behaviors. Without a fairness assumption, the checker can choose a behavior that simply stops taking steps, so a property such as `@eventually` can fail even though the state has an enabled action. Marking the action with `@fair` or `@strongFair` adds the assumption that the action eventually runs. The examples below use `@fair`.

## A property that holds

Save this as `EventuallyPass.swift`:

```swift
var count: Int = 0

/// @fair
func increment() {
  if count >= 3 { return }
  count += 1
}

/// @eventually
func reachesThree() -> Bool { return count == 3 }
```

Check it:

```sh
.build/debug/tla EventuallyPass.swift
```

```text
Starting... (2026-12-26 21:03:51)
Implied-temporal checking--satisfiability problem has 1 branches.
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:03:51.
Checking temporal properties for the complete state space with 4 total distinct states at (2026-12-26 21:03:51)
Finished checking temporal properties in 0ms at (2026-12-26 21:03:51)
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
4 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

The checker first explores the reachable states, then checks the temporal property over that state space. `@fair` on `increment` means the action cannot be ignored forever while it is enabled. Starting from `count = 0`, `count` reaches 3 and `reachesThree` holds.

## A property that fails

Change the guard so the action stops at 2:

```swift
var count: Int = 0

/// @fair
func increment() {
  if count >= 2 { return }
  count += 1
}

/// @eventually
func reachesThree() -> Bool { return count == 3 }
```

Save it as `EventuallyFail.swift` and check it:

```sh
.build/debug/tla EventuallyFail.swift
```

```text
Starting... (2026-12-26 21:03:51)
Implied-temporal checking--satisfiability problem has 1 branches.
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:03:51.
Checking temporal properties for the complete state space with 3 total distinct states at (2026-12-26 21:03:51)
Error: Temporal property reachesThree was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
count = 0

State 2: <increment line 8, col 14 to line 8, col 52 of module EventuallyFail>
count = 1

State 3: <increment line 8, col 14 to line 8, col 52 of module EventuallyFail>
count = 2

State 4: Stuttering
Finished checking temporal properties in 0ms at (2026-12-26 21:03:51)
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

The command exits with status 13. The counterexample reaches `count = 2`, where `increment` returns early and `reachesThree` never becomes true. The final `Stuttering` state means the behavior stays in `count = 2` forever. `@fair` does not force `increment` to change state here because it is not enabled to change state at 2.

## Combining tags

- Fairness tags go on actions, not on predicates; putting `@fair` on a Boolean function is rejected.
- Temporal tags go on Boolean functions, not on actions.
- A function can carry only one property tag. `@always` combined with a temporal tag or a second temporal tag is rejected.
- Guaranteed progress usually needs both sides: fairness on the action that moves the system, and a temporal property on the condition that must eventually hold.

The full set of CLI options is in [CLI reference](cli.md); see [Limits](limits.md) for what is not supported yet.
