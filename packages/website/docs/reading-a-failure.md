# Reading a failure

Start with the name after `Invariant`. Find that function in the rule file, then read the numbered states in order.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
state = [step |-> [t |-> "editing"], error |-> [t |-> "none"], charges |-> 0]

State 2: <pay line 172, col 3 to line 173, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 0]

State 3: <finish line 177, col 3 to line 178, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 1]

State 4: <pay line 172, col 3 to line 173, col 21 of module Program>
state = [step |-> [t |-> "paying"], error |-> [t |-> "none"], charges |-> 1]

State 5: <finish line 177, col 3 to line 178, col 21 of module Program>
state = [step |-> [t |-> "paid"], error |-> [t |-> "none"], charges |-> 2]
```

State 1 shows the initial value. Each later heading names the call that produced the state below it. Line numbers refer to the generated TLA+ module.

In state 3 the payment has finished and `charges` is one. State 4 shows that `pay` is still allowed. The next `finish` raises the count to two. The [quickstart](/quickstart) checks a fix with the original rule.
