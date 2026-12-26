# Temporal properties

Doc comment tags state rules about steps, state-space reduction, and the future, such as `@always`, `@eventually`, `@fair`, `@view`, `@symmetric`, and `@refines`.

## The tags

Write a tag in a `///` doc comment above a function.

| Tag | Description |
| --- | --- |
| `@always` | An invariant: the function returns `true` in every state |
| `@eventually` | The function returns `true` at some point |
| `@alwaysEventually` | The function returns `true` again and again, forever |
| `@eventuallyAlways` | From some point on, the function returns `true` forever |
| `@leadsTo other` | After the function returns `true`, `other` returns `true` too |
| `@fair`, `@strongFair` | TLA-swift ignores runs that could call the action forever but never do |
| `@constraint` | Not supported yet (`unsupported doc tag @constraint`) |
| `@actionConstraint` | Not supported yet (`unsupported doc tag @actionConstraint`) |
| `@view` | Not supported yet (`unsupported doc tag @view`) |
| `@symmetric` | Not supported yet (`unsupported doc tag @symmetric`) |
| `@refines path [Spec]` | Not supported yet (`unsupported doc tag @refines`) |

A function carries one property tag, and fairness tags apply only to actions. The sections below use the supported tags.

## A liveness property fails when the model can stall

An invariant says a bad state is never reached. A liveness property says a good state is reached at some point. `@eventually` states one. Save this as `Stall.swift`:

```swift
var stage: Int = 0

func start() {
  if stage != 0 { return }
  stage = 1
}

func finish() {
  if stage != 1 { return }
  stage = 2
}

/// @eventually
func finishes() -> Bool { return stage == 2 }
```

Every path through `start` and `finish` ends in stage 2. Running `.build/debug/tla Stall.swift`, the run still fails:

```text
Starting... (2026-12-26 21:28:42)
Implied-temporal checking--satisfiability problem has 1 branches.
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 21:28:42.
Checking temporal properties for the complete state space with 3 total distinct states at (2026-12-26 21:28:42)
Error: Temporal property finishes was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
stage = 0

State 2: Stuttering
Finished checking temporal properties in 0ms at 2026-12-26 21:28:42
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

`Stuttering` means the state stays the same forever. Nothing in the file says that `start` or `finish` is ever called. A job that never starts is a legal run of this model. The command exits with status 13.

## Fairness rules out the stalled runs

Fairness is the requirement that an action that can run does run. Tag both actions with `@fair`. Save this as `Fair.swift`:

```swift
var stage: Int = 0

/// @fair
func start() {
  if stage != 0 { return }
  stage = 1
}

/// @fair
func finish() {
  if stage != 1 { return }
  stage = 2
}

/// @eventually
func finishes() -> Bool { return stage == 2 }
```

Running `.build/debug/tla Fair.swift` passes with 3 distinct states:

```text
Finished checking temporal properties in 0ms at (2026-12-26 21:28:42)
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
```

Tag only `finish` and the run fails with `State 2: Stuttering` after the initial state, because `start` may never be called.

Add `@fair` only where the real system gives that guarantee. A scheduler that retries gives it. A user who may never click doesn't.

## Strong fairness for an action that can't always run

`@fair` covers an action that can run from some point on without a break. It doesn't cover an action that other steps keep switching off. Save this as `Weak.swift`:

```swift
var serverUp: Bool = true
var isSent: Bool = false

/// @fair
func flap() {
  serverUp = !serverUp
}

/// @fair
func send() {
  if !serverUp || isSent { return }
  isSent = true
}

/// @eventually
func delivers() -> Bool { return isSent }
```

Running `.build/debug/tla Weak.swift` gives:

```text
Error: Temporal property delivers was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
/\ isSent = FALSE
/\ serverUp = TRUE

State 2: <flap line 8, col 9 to line 8, col 59 of module Weak>
/\ isSent = FALSE
/\ serverUp = FALSE

Back to state 1: <flap line 8, col 9 to line 8, col 59 of module Weak>
```

`Back to state 1` means the run loops. The server flaps forever and `send` is never called. Change the tag on `send` to `@strongFair` and the run passes with 4 distinct states. Strong fairness requires the call when the action can run again and again, even with breaks.

## Repeating and settling

`@alwaysEventually` and `@eventuallyAlways` differ on a loop. Save this as `Light.swift`:

```swift
var green: Bool = false

/// @fair
func toggle() {
  green = !green
}

/// @alwaysEventually
func turnsGreen() -> Bool { return green }

/// @eventuallyAlways
func staysGreen() -> Bool { return green }
```

Running `.build/debug/tla Light.swift` gives:

```text
Error: Temporal property staysGreen was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
green = FALSE

State 2: <toggle line 8, col 11 to line 8, col 35 of module Light>
green = TRUE

Back to state 1: <toggle line 8, col 11 to line 8, col 35 of module Light>
```

`turnsGreen` holds, because green comes back again and again. A run with only that property passes. `staysGreen` fails, because the light never settles on green.

## One state leads to another

`@leadsTo` names a second function. The second function can be a helper that you don't tag as a property:

```swift
var stage: Int = 0

/// @fair
func start() { if stage == 0 { stage = 1 } }

/// @fair
func finish() { if stage == 1 { stage = 2 } }

func isDone() -> Bool { return stage == 2 }

/// @leadsTo isDone
func isRunning() -> Bool { return stage == 1 }
```

The run passes with 3 distinct states. Every state where the job is running is followed by a state where it is done.

## A rule about each step

Not supported yet. A function tagged `@always` that takes the state before the step is rejected. Saved as `alwaysp.swift`:

```swift
var count: Int = 0

func step() {
  if count < 4 { count += 1 }
}

func reset() {
  if count == 5 { count = 0 }
}

/// @always
func neverDecreases(before: Int) -> Bool { return count >= before }
```

Running `.build/debug/tla alwaysp.swift` gives:

```text
Error: alwaysp.swift:12:6: function parameters are not supported for properties yet
```

Invariants over one state and the temporal tags above work today.

## Cut the search with a constraint

Not supported yet. A `@constraint` function is rejected with `unsupported doc tag @constraint`; guards inside actions are how you bound the search today. A bug outside the guarded states is outside the search.

## Prune transitions with `@actionConstraint`

Not supported yet. A `@actionConstraint` function is rejected with `unsupported doc tag @actionConstraint`; guards inside an action are what prune transitions today.

## Collapse irrelevant fields with `@view`

Not supported yet. A `@view` function is rejected with `unsupported doc tag @view`; TLA-swift deduplicates states by the full generated state today.

## Collapse interchangeable values with `@symmetric`

Not supported yet. A `@symmetric` tag is rejected with `unsupported doc tag @symmetric`; there is no symmetry reduction today.

## Prove refinement against an abstract contract with `@refines`

Not supported yet. A `@refines` tag is rejected with `unsupported doc tag @refines`; TLA+ modules and Swift models are checked on their own today.

Next, read [Reading a failure](/reading-a-failure) for the parts of these outputs line by line.
