<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 14.

#### New failures

- `"Swift traps: a failed precondition or fatal error"`. The base stopped at another failure, so this one may not be new.

  ```text
  Error: The first argument of Assert evaluated to FALSE; the second argument was:
  "Swift traps: a failed precondition or fatal error"
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [index |-> 0, items |-> <<1, 2>>]
  ```

#### Not known

These fail on the base. The head stopped at another failure first.

- `"Swift traps: Index out of range"`

  ```text
  Error: The first argument of Assert evaluated to FALSE; the second argument was:
  "Swift traps: Index out of range"
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [index |-> 0, items |-> <<1, 2>>]

  State 2: <next line 57, col 3 to line 58, col 16 of module Program>
  G = [index |-> 1, items |-> <<1, 2>>]

  State 3: <next line 57, col 3 to line 58, col 16 of module Program>
  G = [index |-> 3, items |-> <<1, 2>>]
  ```
