<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 12.

#### New failures

- `Small` in `Two.tla`

  ```text
  Error: Invariant Small is violated.
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  x = 0

  State 2: <Next line 5, col 9 to line 5, col 27 of module Two>
  x = 1

  State 3: <Next line 5, col 9 to line 5, col 27 of module Two>
  x = 2
  ```
