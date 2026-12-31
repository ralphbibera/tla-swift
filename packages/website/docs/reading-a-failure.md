# Reading a failure

Start with the name after `Invariant`. Find that function in the rule file, then read the numbered states in order.

```shell
tla examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
Error: Invariant chargesOnce is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
/\ step = "editing"
/\ charges = 0
/\ error = nil

State 2: <pay>
/\ step = "paying"
/\ charges = 0
/\ error = nil

State 3: <finish>
/\ step = "paid"
/\ charges = 1
/\ error = nil

State 4: <pay>
/\ step = "paying"
/\ charges = 1
/\ error = nil

State 5: <finish>
/\ step = "paid"
/\ charges = 2
/\ error = nil
```

State 1 shows the initial value. Each later heading names the call that produced the state below it. Line numbers refer to the generated TLA+ module.

In state 3 the payment has finished and `charges` is one. State 4 shows that `pay` is still allowed. The next `finish` raises the count to two. The [quickstart](/quickstart) checks a fix with the original rule.
