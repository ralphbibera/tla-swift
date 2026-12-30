# Introduction

TLA-swift checks whether a sequence of calls can break a rule you write in Swift. Keep your app code unchanged and pass the rule in a second file.

The [quickstart](/quickstart) shows a checkout that can charge a customer twice. The checker finds the four calls needed to reproduce it.

A passing check covers the starting states, calls and inputs the model includes. The [limits](/limits) explain what can be omitted. For a property that must hold beyond a finite search, see [proving](/proving).

You can also [check a TLA+ specification](/checking-tla) directly.
