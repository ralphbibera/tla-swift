<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 12.

Not on the base: `Sources/Shop.swift`.

#### New failures

- `stockIsNotNegative`

  ```text
  Error: Invariant stockIsNotNegative is violated.
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [stock |-> 2]

  State 2: <buy line 42, col 3 to line 43, col 16 of module Program>
  G = [stock |-> 1]

  State 3: <buy line 42, col 3 to line 43, col 16 of module Program>
  G = [stock |-> 0]

  State 4: <buy line 42, col 3 to line 43, col 16 of module Program>
  G = [stock |-> -1]
  ```
