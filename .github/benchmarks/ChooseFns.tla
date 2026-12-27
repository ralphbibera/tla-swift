---- MODULE ChooseFns ----
EXTENDS Naturals, FiniteSets
VARIABLES f, g

Init ==
  /\ f = [i \in 0..2 |-> 0]
  /\ g = [i \in 0..2 |-> 0]

Next ==
  \/ \E i \in 0..2:
       /\ f' = [f EXCEPT ![i] = CHOOSE v \in 0..5 : v = (f[i] + 1) % 6]
       /\ g' = g
  \/ \E i \in 0..2:
       /\ g' = [g EXCEPT ![i] = CHOOSE v \in 0..5 : v = (g[i] + 1) % 6]
       /\ f' = f

Range ==
  /\ \A i \in 0..2: f[i] \in 0..5
  /\ \A i \in 0..2: g[i] \in 0..5

====
