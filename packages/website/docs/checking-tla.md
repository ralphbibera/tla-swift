# Checking a TLA+ spec

The same `tla` command checks a TLA+ module with a TLC configuration file. This page writes a small module, checks it, breaks its invariant, and reaches a deadlock.

## Write a spec and its configuration

Save this as `Lamp.tla`:

```tla
---- MODULE Lamp ----
VARIABLE lamp
Init == lamp = "off"
Next ==
  \/ lamp = "off" /\ lamp' = "on"
  \/ lamp = "on" /\ lamp' = "off"
====
```

Save the configuration next to it as `Lamp.cfg`:

```text
INIT Init
NEXT Next
```

The module name must match the file name. The configuration names the initial-state predicate and the next-state relation.

## Run a check that passes

```sh
.build/debug/tla Lamp.tla
```

```text
Starting... (2026-12-26 20:53:27)
Computing initial states...
Finished computing initial states: 1 distinct state generated at 2026-12-26 20:53:27.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 1.1E-19
3 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

`tla Lamp` without the suffix checks the same module. `-config other.cfg` reads a different configuration.

## Operators come from EXTENDS

A module sees its own definitions plus what it extends. Standard operators such as `<` and `+` are not built in without an `EXTENDS`. Put them in the module:

```tla
---- MODULE Halt ----
EXTENDS Naturals
VARIABLE x
Init == x = 0
Next == x < 2 /\ x' = x + 1
====
```

Save its configuration next to it as `Halt.cfg`:

```text
INIT Init
NEXT Next
```

Without `EXTENDS Naturals`, using `<` fails with status 150:

```text
Semantic errors:

line 5, col 9 to line 5, col 13 of module Halt

Unknown operator: `<`.
```

The standard modules are built in, so `EXTENDS` finds them without a file: `Naturals`, `Integers`, `Reals`, `Sequences`, `FiniteSets`, `Bags`, `Json`, `Randomization`, `RealTime`, `TLC`, `TLCExt` and `Toolbox`. The community modules, such as `SequencesExt`, `FiniteSetsExt`, `Functions`, `Folds`, `CSV`, `IOUtils` and `Bitwise`, are not built in, as with TLC. Copy the ones that your model names, and the ones that they name, from the `modules` folder of the [download](https://github.com/ralphbibera/tla-swift/releases) or from `packages/tla-swift/modules` to the folder of your model. Otherwise the check stops with `Cannot find source file for module`. A `.tla` file next to the checked module with the same name wins over the built-in copy.

## Break the invariant

Add an invariant to a copy of the lamp model and name it in its configuration. `LampBad.tla`:

```tla
---- MODULE LampBad ----
VARIABLE lamp
Init == lamp = "off"
Next ==
  \/ lamp = "off" /\ lamp' = "on"
  \/ lamp = "on" /\ lamp' = "off"
LampOff == lamp = "off"
====
```

`LampBad.cfg`:

```text
INIT Init
NEXT Next
INVARIANT LampOff
```

Check it:

```sh
.build/debug/tla -config LampBad.cfg LampBad.tla
```

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Invariant LampOff is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
lamp = "off"

State 2: <Next line 5, col 6 to line 5, col 33 of module LampBad>
lamp = "on"

2 states generated, 2 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 2.
```

The exit status is 12. The trace has two states: the initial state and the step `Next` that turns the lamp on.

## Find a deadlock

In `Halt.tla` above, `x = 2` has no successor because `Next` requires `x < 2`. By default that is a deadlock:

```sh
.build/debug/tla Halt.tla
```

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Error: Deadlock reached.
Error: The behavior up to this point is:
State 1: <Initial predicate>
x = 0

State 2: <Next line 5, col 9 to line 5, col 27 of module Halt>
x = 1

State 3: <Next line 5, col 9 to line 5, col 27 of module Halt>
x = 2

3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
```

The exit status is 11. Pass `-deadlock` to disable deadlock checking; the same model then passes:

```sh
.build/debug/tla -deadlock Halt.tla
```

```text
Starting... (<time>)
Computing initial states...
Finished computing initial states: 1 distinct state generated at <time>.
Model checking completed. No error has been found.
  Estimates of the probability that TLC did not check all reachable states
  because two distinct states had the same fingerprint:
  calculated (optimistic):  val = 0.0
3 states generated, 3 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 3.
The average outdegree of the complete state graph is 1 (minimum is 0, the maximum 1 and the 95th percentile is 1).
```

The same setting can be written in a configuration file as `CHECK_DEADLOCK FALSE`.

## Configuration keywords

The configuration reader accepts these keywords: `INIT`, `NEXT`, `SPECIFICATION`, `INVARIANT`/`INVARIANTS`, `PROPERTY`/`PROPERTIES`, `CONSTRAINT`/`CONSTRAINTS`, `ACTION_CONSTRAINT`/`ACTION_CONSTRAINTS`, `POSTCONDITION`/`POSTCONDITIONS`, `POSSIBLE`, `CONSTANT`/`CONSTANTS`, `SYMMETRY`, `VIEW`, `ALIAS` and `CHECK_DEADLOCK`. Constants can be assigned values or operator definitions in the configuration. Not every combination is covered by regression tests yet; the checks shown on this page are the ones exercised for this guide.

For the full list of options and exit statuses, see [CLI reference](cli.md).
