# Continuous integration

Install a Swift 6 toolchain and `tla` on the runner. Run the same files as in development. Let a nonzero exit status fail the job and keep the log, including coverage notes.

## GitHub Actions

Run the [quickstart](/quickstart) example from the repository root. This command exits with status 12. The last line is a GitHub Actions annotation.

```shell
tla -github examples/app-code/Checkout.swift examples/app-code/CheckoutRules.swift
```

```text
::error file=examples/app-code/Checkout.swift,title=tla-swift::tla-swift stops with exit status 12. The job log has its output.
```

For a passing example, run the repository's counter from the repository root.

```shell
tla examples/swift-source/Counter.swift
```

```text
search: all reachable states, or every order of up to 6 calls if there are more than 10000
Model checking completed. No error has been found.
9 states generated, 4 distinct states found, 0 states left on queue.
```

## Compare a pull request with its base

The repository is also a GitHub Action. It installs a release binary, so the job needs a Swift toolchain but doesn't build tla-swift. On a pull request it checks your files on the base and on the head. Then it comments with what changed, and updates that comment on later pushes.

```yaml
on: pull_request
permissions:
  contents: read
  pull-requests: write

jobs:
  tla:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: ralphbibera/tla-swift@v0.1.0
        with:
          specs: Sources/Shop/Cart.swift Sources/Shop/CartRules.swift
```

`specs` takes files, directories and globs, separated by spaces. The action checks all Swift files in it as one program, because the shell expands a glob there. To check independent models, run `tla "models/*.swift"` in a step of its own. `args` passes more flags to `tla`, and `version` picks a release. The job fails if the head fails, whatever the base does. The same text goes to the job summary.

The comment has these parts, and leaves out the empty ones:

| Part | Meaning |
| --- | --- |
| New failures | Fails on the head, and the base didn't report it |
| Still failing | Fails on both |
| Not known | Fails on the base, but the head stopped at another failure first |
| Fixed | Fails on the base, and the head passes and still has the rule |
| Coverage that got worse | A rule, function or state variable that is no longer checked, a new `NOT COVERED` line, or a smaller search |
| Other coverage changes | New rules and functions, and `NOT COVERED` lines that went away |

A pull request that passes only because it removed a rule gets this comment:

```markdown
Everything passes on this pull request's head. **It covers less than the base.**

#### Coverage that got worse

- No longer a rule: `isNotNegative`
- No longer called: `Cart.clear()`
- Not covered: `Cart.clear(at:) takes a any Decoder, and tla-swift doesn't know which values to try: no type of the program conforms to it`
- Not covered: `code outside that sets items directly`
```

`tla` stops at the first failure. If both sides fail on different rules, the comment says that the head's failure may not be new. If the base doesn't compile or can't be fetched, the comment shows why and counts every failure on the head as new. A TLA+ run doesn't print its rules, so the comment can't see a rule that left a `.cfg` file.

- On `push`, and on every event other than `pull_request`, there is no base. The action checks the files once, writes the job summary and doesn't comment.
- A pull request from a fork gets no comment, because its token can't write one. Read the job summary instead.
- Without `pull-requests: write`, the action prints a warning in place of the comment. The job's result doesn't change.
- If a pull request runs the action more than once, for example in a matrix, give each use its own `name`. Otherwise they overwrite each other's comment.
- The check of the base makes the job take about twice as long.

## Exit statuses

Check [exit statuses](/cli#exit-status) to distinguish a rule violation from a compiler or translation error.
