# Coding agents

Paste this prompt into your coding agent from the root of your project.

```text
Read https://ralphbibera.github.io/tla-swift/llms.txt, then use TLA-swift to check the Swift code in this project. Show me each violation it finds with the calls that cause it, and ask before you change any code.
```

The [Markdown index](/llms.txt) tells the agent to install the `tla` skill and links to each guide. The skill explains how to install `tla`, write rules, read the output and report a failure. You can also install it yourself. This needs Node.

```shell
npx skills add ralphbibera/tla-swift --skill tla -y
```

## Ask for one rule

Ask the agent to keep the code under test unchanged. State the behavior you expect and which methods callers can use. For example, give it this task.

> Check whether a checkout can charge a customer twice. Put an `@always` rule in a separate Swift file. Run the checker with both files. Report the actions, input samples, call bound and omitted code. If the rule fails, list the calls in order. Ask before editing app code.

Compare the result with the [quickstart](/quickstart). Check that the agent included the methods you care about and did not weaken the rule to make it pass.
