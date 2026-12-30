# Coding agents

Ask the agent to keep the code under test unchanged. State the behavior you expect and which methods callers can use. For example, give it this task.

> Check whether a checkout can charge a customer twice. Put an `@always` rule in a separate Swift file. Run the checker with both files. Report the actions, input samples, call bound and omitted code. If the rule fails, list the calls in order. Ask before editing app code.

Compare the result with the [quickstart](/quickstart). Check that the agent included the methods you care about and did not weaken the rule to make it pass.

The [Markdown index](/llms.txt) links to each guide.
