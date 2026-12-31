# Temporal properties

An `@eventually` rule must become true at least once on every run allowed by the model. It can already be true in the initial state.

## A run can stop making progress

Save this as `Stall.swift`.

```swift
var stage = 0
func advance() { if stage < 3 { stage += 1 } }
/// @eventually
func finishes() -> Bool { stage == 3 }
```

```shell
tla Stall.swift
```

```text
Error: Temporal property finishes was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
G = [stage |-> 0]

State 2: <advance line 56, col 3 to line 57, col 16 of module Program>
G = [stage |-> 1]

State 3: <advance line 56, col 3 to line 57, col 16 of module Program>
G = [stage |-> 2]

State 4: Stuttering
```

The command exits with status 13. `Stuttering` means the state can stay unchanged forever. Nothing requires a third call.

## Require progress

Add `@fair` above the action only if the system guarantees that a continuously enabled action eventually runs.

Save this as `Fair.swift`.

```swift
var stage = 0
/// @fair
func advance() { if stage < 3 { stage += 1 } }
/// @eventually
func finishes() -> Bool { stage == 3 }
```

```shell
tla Fair.swift
```

```text
search: all reachable states, without a call bound
Model checking completed. No error has been found.
5 states generated, 4 distinct states found, 0 states left on queue.
```

| Tag | Requirement |
| --- | --- |
| `@fair` | A continuously enabled action eventually runs. |
| `@strongFair` | An action enabled infinitely often runs infinitely often. |
| `@alwaysEventually` | The predicate keeps becoming or staying true. |
| `@eventuallyAlways` | From some point on, the predicate stays true. |
| `@leadsTo other` | Whenever this rule holds, `other` holds then or later. Both functions take the same parameters. |

These checks need a finite state graph. A call cutoff could hide a cycle, so the checker ignores `-calls` for liveness and refuses a search that exceeds 10,000 distinct states. See [Limits](/limits).

## Check Swift against a TLA+ specification

Place `/// @refines Abstract.tla` above a synchronous, nonthrowing Swift function. The path is relative to the Swift file. The function takes the concrete value state and returns a struct with one stored field per abstract variable, with matching names. For example, a function mapping a bank account to a specification with `VARIABLE n` can return a struct with an integer field `n` containing the balance.

The initial mapping must satisfy the abstract initial predicate. Each call must follow the abstract next-state relation or leave the mapped state unchanged. The checker uses `Init` and `Next` by default and reads constants and either `INIT` and `NEXT` or `SPECIFICATION` from an adjacent `.cfg` file. Separate invariants listed in that config are outside this check.

Use a finite state graph and a self-contained TLA+ module with standard library imports. For a `.tla` contract, heap objects and async calls are unsupported. To check against another Swift program, see [Separate models](/separate-models).
