<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 12.

The base could not be checked, so every failure on the head counts as new:

- `Sources/Shop.swift:4:12: error: cannot find 'one' in scope`

  ```text
  TlaError: tla-swift can't check this: the Swift compiler can't compile this:
  Sources/Shop.swift:4:12: error: cannot find 'one' in scope
  2 | func buy() {
  3 |   if stock == 0 { return }
  4 |   stock -= one
    |            `- error: cannot find 'one' in scope
  5 | }
  6 | /// @always
  ```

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
