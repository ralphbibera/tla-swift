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
search: all reachable states, without a call bound
Model checking completed. No error has been found.
9 states generated, 4 distinct states found, 0 states left on queue.
```

Check [exit statuses](/cli#exit-status) to distinguish a rule violation from a compiler or translation error.
