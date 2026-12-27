# Temporal properties

Doc comment tags state rules about steps, state-space reduction, and the future, such as `@always`, `@eventually`, `@fair`, `@view`, `@symmetric`, and `@refines`.

## The tags

Write a tag in a `///` doc comment above a function (or above an `enum` for `@symmetric`).

| Tag | Description |
| --- | --- |
| `@always` | An invariant: the function returns `true` in every state, or, with one parameter naming the state before the step, every step |
| `@eventually` | The function returns `true` at some point |
| `@alwaysEventually` | The function returns `true` again and again, forever |
| `@eventuallyAlways` | From some point on, the function returns `true` forever |
| `@leadsTo other` | After the function returns `true`, `other` returns `true` too |
| `@fair`, `@strongFair` | TLA-swift ignores runs that could call the action forever but never do |
| `@constraint` | TLA-swift doesn't search past states where the function returns `false` |
| `@actionConstraint` | TLA-swift prunes transitions where the function returns `false` |
| `@view` | Projects concrete state down to the abstract state used to deduplicate explored states |
| `@symmetric` | Marks an enum on a `type` declaration as interchangeable (reduces states by N!) |
| `@refines path [Spec]` | Checks that the model refines an abstract `.tla` contract via the refinement mapping |

A function carries one property tag, and fairness tags apply only to actions.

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

State 2: <start line 16, col 10 to line 16, col 38 of module Stall>
stage = 1

State 3: Stuttering
Finished checking temporal properties in 0ms at 2026-12-26 21:28:42
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

`Stuttering` means the state stays the same forever. Nothing in the file says that `finish` is ever called once `start` has run. A job that starts and then stalls is a legal run of this model. The command exits with status 13.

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
Parsing file /Weak.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Parsing file SequencesExt.tla
Parsing file FiniteSetsExt.tla
Parsing file Folds.tla
Parsing file Functions.tla
Parsing file Bags.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Folds
Semantic processing of module Functions
Semantic processing of module FiniteSetsExt
Semantic processing of module Bags
Semantic processing of module SequencesExt
Semantic processing of module Weak
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module Weak
Starting... (<time>)
Implied-temporal checking--satisfiability problem has 1 branches.
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Checking temporal properties for the complete state space with 4 total distinct states at <time>
Error: Temporal property delivers was violated.

Error: The following behavior constitutes a counter-example:

State 1: <Initial predicate>
/\ isSent = FALSE
/\ serverUp = TRUE

State 2: <flap line 16, col 9 to line 16, col 59 of module Weak>
/\ isSent = FALSE
/\ serverUp = FALSE

Back to state 1: <flap line 16, col 9 to line 16, col 59 of module Weak>

Finished checking temporal properties in <time>
6 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
Finished in 00s at <time>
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

State 2: <toggle line 16, col 11 to line 16, col 35 of module Light>
green = TRUE

Back to state 1: <toggle line 16, col 11 to line 16, col 35 of module Light>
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

A target that never becomes true fails the property. Save this as `leads_to_fail.swift`:

```swift
var count: Int = 0

/// @fair
func increment() { if count < 2 { count += 1 } }

func isThree() -> Bool { return count == 3 }

/// @leadsTo isThree
func isOne() -> Bool { return count == 1 }
```

Running `.build/debug/tla leads_to_fail.swift` gives exit status 13 and the error:

```text
Error: Temporal property isOne was violated.
```

## A rule about each step

An `@always` function takes one parameter, the state before the step. It reads the state after the step from the variables. The parameter is a labeled tuple or a struct whose fields name state variables. Save this as `Order.swift`:

```swift
var count: Int = 0

func step() {
  if count < 3 { count += 1 }
}

func reset() {
  if count == 3 { count = 0 }
}

/// @always
func neverDecreases(before: (count: Int)) -> Bool { return count >= before.count }
```

Running `.build/debug/tla Order.swift` gives:

```text
Error: Action property neverDecreases is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0

State 2: <step line 16, col 9 to line 16, col 69 of module Order>
count = 1

State 3: <step line 16, col 9 to line 16, col 69 of module Order>
count = 2

State 4: <step line 16, col 9 to line 16, col 69 of module Order>
count = 3

State 5: <reset line 18, col 10 to line 18, col 60 of module Order>
count = 0

9 states generated, 4 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

The last step is the one that broke the rule. The command exits with status 13.

## Cut the search with a constraint

`@constraint` limits the search instead of checking a rule. This counter has no upper bound. Save this as `Constraint.swift`:

```swift
var count: Int = 0

func increment() {
  count += 1
}

/// @constraint
func small() -> Bool { return count < 3 }

func notNegative() -> Bool { return count >= 0 }
```

Running `.build/debug/tla Constraint.swift` passes with 3 distinct states, where `count` is 0, 1 or 2:

```text
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 1.6E-19
4 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

A bug inside the constraint still fails. Save this as `constraint_fail.swift`:

```swift
var count: Int = 0

func increment() {
  count += 1
}

/// @constraint
func small() -> Bool { return count < 3 }

/// @always
func notTwo() -> Bool { return count != 2 }
```

Running `.build/debug/tla constraint_fail.swift` gives exit status 12 and the error:

```text
Error: Invariant notTwo is violated.
State 3: <increment line 16, col 14 to line 16, col 41 of module constraint_fail>
count = 2
```

A bug that needs `count = 3` is outside the search.

## Prune transitions with `@actionConstraint`

`@actionConstraint` prunes individual transitions instead of whole states. Some syntax keeps the constraint true only for the next state. Save this as `Jump.swift`:

```swift
var count: Int = 0

func jump() {
  if count < 2 { count += 2 }
}

/// @actionConstraint
func oneStep() -> Bool { return count < 2 }

func notNegative() -> Bool { return count >= 0 }
```

Running `.build/debug/tla Jump.swift` keeps the search to 1 distinct state:

```text
Model checking completed. No error has been found.
2 states generated, 1 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 1.
```

An invariant can still fail on an allowed state. Save this as `action_constraint_fail.swift`:

```swift
var count: Int = 0

func step() {
  if count < 3 { count += 1 }
}

/// @actionConstraint
func oneStep() -> Bool { return count < 3 }

/// @always
func notTwo() -> Bool { return count != 2 }
```

Running `.build/debug/tla action_constraint_fail.swift` gives exit status 12 and the error:

```text
Error: Invariant notTwo is violated.
State 3: <step line 16, col 9 to line 16, col 69 of module action_constraint_fail>
count = 2
```

## Collapse irrelevant fields with `@view`

Real code often carries telemetry counters, timestamps or random nonces that multiply the state space without affecting correctness. `@view` projects the concrete state down to the abstract state TLA-swift uses to deduplicate visited states, while invariants and actions still run against the real values. Save this as `View.swift`:

```swift
var count: Int = 0
var nonce: Bool = false

func step() {
  nonce = !nonce
  if count < 2 { count += 1 }
}

/// @view
func view() -> Int { return count }

/// @always
func notNegative() -> Bool { return count >= 0 }
```

Running `.build/debug/tla View.swift` reports 3 distinct states even though `nonce` flips on every step:

```text
Model checking completed. No error has been found.
4 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

The view does not change which concrete states are checked. Save this as `view_fail.swift`:

```swift
var count: Int = 0
var nonce: Bool = false

func step() {
  nonce = !nonce
  if count < 2 { count += 1 }
}

/// @view
func view() -> Int { return count }

/// @always
func atMostOne() -> Bool { return count <= 1 }
```

Running `.build/debug/tla view_fail.swift` gives exit status 12 and the error:

```text
Error: Invariant atMostOne is violated.
State 3: <step line 16, col 9 to line 16, col 90 of module view_fail>
/\ nonce = FALSE
/\ count = 2
```

## Collapse interchangeable values with `@symmetric`

Tag an enum with `@symmetric` to tell TLA-swift that its cases are interchangeable (such as user IDs, node IDs, or keys). TLA-swift checks one representative per permutation orbit, cutting the state space by up to _N_!. Save this as `Color.swift`:

```swift
/// @symmetric
enum Color {
  case red, green
}

var color: Color = "red"

func toggle() {
  color = color == "red" ? "green" : "red"
}

/// @always
func known() -> Bool { return color == "red" || color == "green" }
```

Running `.build/debug/tla Color.swift` passes with 1 distinct state:

```text
Model checking completed. No error has been found.
2 states generated, 1 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 1.
```

An invariant on other state still fails. Save this as `symmetric_fail.swift`:

```swift
/// @symmetric
enum Color {
  case red, green
}

var color: Color = "red"
var count: Int = 0

func toggle() {
  color = color == "red" ? "green" : "red"
  count = 1
}

/// @always
func zero() -> Bool { return count == 0 }
```

Running `.build/debug/tla symmetric_fail.swift` gives exit status 12 and the error:

```text
Parsing file /symmetric_fail.swift
Parsing file Integers.tla
Parsing file Naturals.tla
Parsing file Sequences.tla
Parsing file FiniteSets.tla
Parsing file TLC.tla
Parsing file SequencesExt.tla
Parsing file FiniteSetsExt.tla
Parsing file Folds.tla
Parsing file Functions.tla
Parsing file Bags.tla
Semantic processing of module Naturals
Semantic processing of module Integers
Semantic processing of module Sequences
Semantic processing of module FiniteSets
Semantic processing of module TLC
Semantic processing of module Folds
Semantic processing of module Functions
Semantic processing of module FiniteSetsExt
Semantic processing of module Bags
Semantic processing of module SequencesExt
Semantic processing of module symmetric_fail
Linting of module Folds
Linting of module Functions
Linting of module FiniteSetsExt
Linting of module SequencesExt
Linting of module symmetric_fail
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant zero is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ color = red
/\ count = 0

State 2: <toggle line 16, col 11 to line 16, col 79 of module symmetric_fail>
/\ color = green
/\ count = 1

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
Finished in 00s at <time>
```

The tag is your promise that no code singles out one member. TLA-swift trusts it, as TLC trusts `SYMMETRY`, so a check that names a member may miss a violation.

## Prove refinement against an abstract contract with `@refines`

`@refines` checks that a concrete Swift model refines an abstract `.tla` specification. The tagged function defines the refinement mapping from concrete state to the abstract state's variables; concrete steps that leave the mapped abstract state unchanged are allowed as stuttering steps. Save this abstract module as `AbstractCounter.tla`:

```tla
---- MODULE AbstractCounter ----
EXTENDS Integers
VARIABLES count
Init == count = 0
Next == count' = IF count < 2 THEN count + 1 ELSE count
====
```

Save the model as `Concrete.swift` and run `.build/debug/tla Concrete.swift`:

```swift
var count: Int = 0

func step() {
  if count < 2 { count += 1 }
}

/// @refines ./AbstractCounter.tla
func refinesCounter() -> (count: Int) { return (count: count) }
```

The run passes with 3 distinct states and exits with status 0. The abstract file is read from the path after the tag; a `@refines ./AbstractCounter.tla Spec` form can name a `Spec` operator in it.

A concrete step the abstract spec forbids fails the refinement property. Save this as `refines_fail.swift`:

```swift
var count: Int = 0

func step() {
  if count < 3 { count += 1 }
}

/// @refines ./AbstractCounter.tla
func refinesCounter() -> (count: Int) { return (count: count) }
```

Running `.build/debug/tla refines_fail.swift` gives exit status 13 and the error:

```text
Error: Action property line 24, col 47 to line 24, col 99 of module refines_fail is violated.
State 4: <step line 16, col 9 to line 16, col 69 of module refines_fail>
count = 3
```

Next, read [Reading a failure](/reading-a-failure) for the parts of these outputs line by line.
