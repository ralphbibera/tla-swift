---- MODULE Counter3D ----
EXTENDS Naturals
VARIABLES a, b, c
Init == a = 0 /\ b = 0 /\ c = 0
Next ==
  \/ a < 57 /\ a' = a + 1 /\ b' = b /\ c' = c
  \/ a = 57 /\ b < 57 /\ a' = 0 /\ b' = b + 1 /\ c' = c
  \/ a = 57 /\ b = 57 /\ c < 57 /\ a' = 0 /\ b' = 0 /\ c' = c + 1
  \/ a = 57 /\ b = 57 /\ c = 57 /\ a' = 0 /\ b' = 0 /\ c' = 0
Bounded == a <= 57 /\ b <= 57 /\ c <= 57
====
