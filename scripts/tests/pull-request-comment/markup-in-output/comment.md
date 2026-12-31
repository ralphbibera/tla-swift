<!-- tla-swift -->

### tla-swift

1 check fails on this pull request's head, with exit status 12.

#### New failures

- `isEmpty`

  `````text
  Error: Invariant isEmpty is violated.
  Error: The behavior up to this point is:
  State 1: <Initial predicate>
  G = [note |-> "", other |-> "</details><script>alert(1)</script>"]

  State 2: <write line 48, col 3 to line 49, col 16 of module Program>
  G = [ note |-> "``` **bold** [x](https://example.com) @octocat #1 <!-- --> ````",
    other |-> "</details><script>alert(1)</script>" ]
  `````
