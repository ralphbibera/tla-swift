# Glossary

One-line meanings of the terms these docs use, in the sense TLA-swift uses them. The examples refer to a counter with one state variable, `count`.

## Terms

| Term | Meaning |
| --- | --- |
| State | One value for every state variable, such as `count = 2`. In Swift, the state variables are the top-level `var` and `let` declarations |
| Action | A way to move from one state to the next. In Swift, a function that changes state, such as `increment` |
| Step | One move from a state to a next state. A call that returns without changing state isn't a step |
| Invariant | A condition that must be true in every state the check reaches, such as `count < 3` or a Boolean function tagged `@always` |
| Check | One run of `tla` on a file |
| Trace | The list of states from an initial state to the state where a property fails |
| State space | Every state that the actions can reach from the initial states |
| Distinct states | The number of different states a check found. Two paths to the same state count once |
| Bound | A finite value range TLA-swift chooses from for an action parameter or an uninitialized state variable, such as `-3..3` for `Int`. It is used in `Init` and parameter quantifiers, not as an invariant on initialized state |
| Deadlock | A state from which no action can take a step. Swift models skip deadlock checking unless you pass `-checkDeadlock` |
| Safety | A property that one finite trace can break. An invariant is a safety property |
| Liveness | A property that says something happens at some point, such as `@eventually`. Only a run that goes on forever can break it |
| Fairness | A rule that leaves out runs where an action could run forever but never does. `@fair` and `@strongFair` set it |
| Constraint | A condition that bounds the search. The checker doesn't search past a state where it's false |
| Model | The system that one check searches: a TLA+ spec with a value or operator for each constant, or a Swift file whose guards keep its state space finite |
| Spec | A description of a system as its initial states and its steps, written in TLA+ |
| Module | One TLA+ file. It starts with `---- MODULE Name ----` and ends with `====` |
| Config | The configuration file `Spec.cfg`. It names the initial-state formula, the next-state formula, the constants and the properties to check |
| Obligation | One formula that a prover backend must prove for a step of a proof |
| TLA+ | The specification language that TLA-swift translates Swift into |
| TLC | The model checker for TLA+ that runs on the Java virtual machine (JVM). `tla` reimplements it |
| tlapm | The TLA+ proof manager, which checks proofs written in TLA+. `tla tlapm` ports it in process and runs its backend provers from `PATH` |
| SANY | The parser and semantic checker for TLA+. TLA-swift ports it, and its messages include `Parse Error` and `Semantic errors` |

## Where each term appears in output

The output of a failed check shows three of these terms:

```text
Error: Invariant small is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
count = 0
```

`Invariant small` is the invariant. The numbered `State` blocks are the trace. The line `4 states generated, 4 distinct states found` reports the distinct states.

[Concepts](/concepts) explains these terms in order with one example.
