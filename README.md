# exaflop-mythos

Test-only variant of the `/exaflop` skill that **forces the mythos-1M adversarial runtime**, bypassing the normal `codex → opus → mythos` fallback chain.

## Why this exists

In the upstream `/exaflop` skill, adversarial review tries codex first, then opus-4-7[1m], then mythos-1M. In practice codex has always succeeded, so the opus and mythos branches have **never been exercised in production**. Forensic analysis of `.batch-runs/batch-*/adversarial-review.md` found zero mythos invocations across all recorded runs.

The mythos branch in `adversarial-chain.sh` also carries a `# mythos model name is placeholder` comment and passes the literal string `"mythos-1M"` to the Claude CLI — which is **not a registered model alias**. Per `claude --help`, accepted aliases are `sonnet`/`opus` or full names like `claude-opus-4-7[1m]`.

This variant is meant to **empirically validate whether mythos-1M resolves to anything** by forcing that branch on every run. Expected outcome: API error about invalid model name. If instead a real response appears in the log, the alias resolved (likely via a user-local config override).

## Usage

Drop the `exaflop-mythos/` directory into `~/.claude/skills/` and invoke:

```
/exaflop-mythos <goal>
```

Then check the adversarial log the run writes — look for `[adv-chain-mythos]` lines for diagnostic output and the mythos-1M response (or the failure) after them.

## Not production

Do not use this to ship real work. Use `/exaflop` for actual adversarial cycles.
