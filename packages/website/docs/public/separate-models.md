# Separate models

Keep rules in a separate Swift file when your existing code exposes the state and actions you want to check. See [Check your app code](/app-code).

Write a separate model when you need to choose exactly where two operations can overlap. Represent each intermediate value explicitly and make each possible step a function. The [race example](/finding-a-race) separates reads from writes.

A result for a separate model applies only to the behavior you encoded. Compare each action and guard with the implementation before drawing conclusions about your app.
