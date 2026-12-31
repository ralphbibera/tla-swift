<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 12.

#### New failures

- `bIsZero`. The base stopped at another failure, so this one may not be new.

  ```text
  Error: Invariant bIsZero is violated.
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [b |-> 0, a |-> 0]

  State 2: <go line 49, col 3 to line 50, col 16 of module Program>
  G = [b |-> 1, a |-> 0]
  ```

#### Not known

These fail on the base. The head stopped at another failure first.

- `aIsZero`

  ```text
  Error: Invariant aIsZero is violated.
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [a |-> 0, b |-> 0]

  State 2: <go line 49, col 3 to line 50, col 16 of module Program>
  G = [a |-> 1, b |-> 0]
  ```
