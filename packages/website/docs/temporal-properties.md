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
