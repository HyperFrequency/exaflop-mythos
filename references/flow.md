# exaflop flow — mechanical details

See SKILL.md for the high-level summary. This file documents implementation
details per phase.

## Phase 0 — pre-flight

Reuses /gigaprompt Phase 0 verbatim. Writes checkpoint.md, initializes
adversarial-review.md (append-only), writes budget.json ledger.

Budget ledger schema:
```json
{ "tokens": <int>, "start_ts": "<ISO>", "last_check_ts": "<ISO>" }
```

Updated after every phase. Budget guard checks the ledger before each phase.

## Phase 1 — parallel persona synthesis

Each persona runs as a separate `claude -p` subprocess via
`scripts/spawn-persona.sh`, with the persona's temperature/top_k/top_p
hinted in the system prompt (the claude CLI may not honor these directly
today; prompt-level hints work as a fallback).

All persona outputs land in:
```
.batch-runs/exaflop-<run_id>/personas/<name>/proposals/loop-<n>.md
```

## Phase 2 — cross-critique

Each persona is spawned again with `--mode critique`. They see their own
proposal (not critiqued) plus peer proposals. They emit structured JSON
per the schema in `references/critique-format.md`.

## Phase 3 — batch-create-eval per proposal

Each persona's proposal becomes its own branch. /batch-create-eval runs
per-branch. Worktree cap is enforced across all three branches combined.

If a persona's proposal is demonstrably unimplementable (e.g., no file
paths named, pure metaphor), the orchestrator skips Phase 3 for that
persona and marks their vote as "absent" in Phase 5. This is the filter
that keeps musician-quant at T=1.4 safe.

## Phase 4 — adversarial review

`scripts/adversarial-chain.sh` tries codex → opus → mythos. Output appended
to adversarial-review.md with the runtime tag. If all three fail, hard-stop.

## Phase 5 — consensus check

`scripts/consensus-check.sh` tallies votes. Each persona contributes one
vote (agree if their critique JSON's agrees outweigh disagrees across all
peers). Adversarial reviewer contributes one vote (agree if latest
adversarial-review.md section contains explicit approval phrasing).

Consensus reached when total votes >= --agreement-threshold (default 4/4).

On no-consensus, persona proposals are regenerated with the adversarial
findings injected as additional constraints (`--mode revise`).

## Phase 6 — termination validation

Inherits /gigaprompt's triple-gate: acceptance criteria green, two
consecutive clean shakedowns, no unresolved high-severity findings.

## Phase 7 — archive

Everything under `.batch-runs/exaflop-<run_id>/` is preserved. No cleanup.
Tearsheet generated from the state, placed at `tearsheet.html` inside the
run directory.
