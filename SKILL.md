---
name: exaflop-mythos
description: Test-only variant of /exaflop that forces the mythos-1M runtime for adversarial review (bypassing the codex → opus → mythos fallback chain). Purpose is empirical — confirm whether the mythos branch in adversarial-chain.sh actually resolves to a valid Claude model alias, since prior runs never fell through to mythos and its model name is marked as a placeholder in the source script. Trigger on `/exaflop-mythos`, "test the mythos path", "force mythos adversarial", or when you want to validate the mythos-1M runtime end-to-end without touching the production /exaflop skill. Same phases, budgets, and persona consortium as /exaflop — only the adversarial runtime selector differs. Do NOT use in production; this will fail fast if mythos-1M is unregistered.
---

# exaflop-mythos (test variant)

> **This is a test/validation skill, not production.** It exists to answer the question: *"does the mythos branch in `adversarial-chain.sh` actually work?"* Forensic analysis of prior batch runs (see `.batch-runs/batch-20260420-105446/adversarial-review.md`) found that codex succeeded on every adversarial cycle, so the script never fell through to mythos — its behavior under real invocation has never been observed.

Identical to `/exaflop` except: **`--adversarial-runtime mythos` is forced.** Codex and opus paths are disabled so the run fails fast if mythos-1M is not a valid Claude model alias.

# exaflop (unchanged description below)

Builds on `/gigaprompt` and `/batch-create-eval`. When a problem is hard enough that single-perspective reasoning keeps missing something, exaflop pits three expert personas against each other with differentiated temperatures, runs parallel worktree implementations for each proposal, and loops adversarial review until consensus.

## When to fire

- Problems where multiple `/gigaprompt` attempts produced inconsistent or incomplete solutions.
- Cross-disciplinary questions where a single framing (engineer / researcher / trader) is provably insufficient.
- Novel work where you want diversity of proposals BEFORE convergence on implementation.
- User explicitly says "nuclear option", "exaflop", "consortium of experts", "max reasoning everywhere".

## When NOT to fire

- Any task `/gigaprompt` alone can handle — don't waste the tokens.
- Research-only questions with no implementation — use parallel-web, research-lookup, etc.
- Tight deadlines where 60–120 min wall clock is unacceptable.

## Flags

```
/exaflop <goal>
  [--personas <comma-list>]       default: ml-expert,engineer,musician-quant
  [--max-loops <n>]               default: 8
  [--agreement-threshold <n>]     default: 4   (3 personas + adversarial)
  [--budget-tokens <n>]           default: 2000000
  [--budget-minutes <n>]          default: 120
  [--worktree-cap <n>]            default: 15
  [--adversarial-runtime <codex|opus|mythos>]   FORCED to mythos; flag ignored (test variant)
  [--dry-run]                     plan only, no spawn
```

## Phases

```
Phase 0   Standard /gigaprompt Phase 0 + budget checkpoint on disk.
Phase 1   3 personas synthesize proposals IN PARALLEL (subprocess or Agent).
          Each sees the full goal + gigaprompt Phase 0 artifacts.
          Persona system prompts: references/personas/{name}.md
          Temperature/top-k per-persona config in persona frontmatter.
Phase 2   Cross-critique. Each persona reviews the other two's proposals.
          Output: structured JSON per {claim, agree/disagree, reason} — see
          references/critique-format.md.
Phase 3   /batch-create-eval spawned PER proposal, each in its own branch.
          Total worktrees capped at --worktree-cap across all three branches.
Phase 4   /codex:adversarial-review --effort max across all three branches.
          Fallback chain on failure:
            codex → claude-opus-4-7[1m] effort max → mythos-1M effort max.
          If all three fail: archive state, hard-stop.
Phase 5   Consensus check. Count votes (3 personas + adversarial reviewer).
          If votes >= --agreement-threshold (default 4/4) → merge and exit.
          Else → inject adversarial findings + disagreements as new
          constraints into persona prompts, loop back to Phase 2.
Phase 6   Termination validation. Two consecutive clean shakedown cycles
          required on the winning branch (inherits /gigaprompt termination
          gate).
Phase 7   Merge, archive all persona transcripts + cross-critique logs.
```

See `references/flow.md` for mechanical details per phase.

## Personas

Each persona is a system prompt + sampling config in `references/personas/<name>.md`:

- **ml-expert** (karpathy-style) — T=0.8, top_p=0.95. First-principles ML reasoning, simplest-model-that-works, pattern recognition from research.
- **engineer** — T=0.4, top_p=0.8. Rigorous implementation, type safety, error paths, test coverage, grounding speculative proposals.
- **musician-quant** — T=1.2, top_k=40. Classical-musician-trained-quant-finance. Neuro-atypical by design — free-thinking but grounded enough to stay implementable. Surfaces lateral framings (market microstructure ↔ counterpoint, ornamentation ↔ alpha decay, modal harmony ↔ regime shifts).

The user can substitute personas via `--personas <comma-list>` — any name matching a file in `references/personas/`. Persona files are editable; the orchestrator reads their frontmatter for temperature/top-k/top-p.

## Budget guards (hard stops)

Any one of these halts the run immediately, archives state, and surfaces:
- `total_tokens_consumed > --budget-tokens`
- `wall_clock_minutes > --budget-minutes`
- `phase_5_iterations > --max-loops` without consensus
- 3 consecutive persona spawn failures (infrastructure, not design)
- 2 consecutive adversarial-review chain failures (all three fallbacks failed)

On hard stop:
- Archive everything to `.batch-runs/exaflop-<run_id>/partial/`
- Surface current leader proposal + reason for halt
- Do NOT silently fallback to a weaker flow

## Evidence + logging

Same scheme as `/gigaprompt`:
- `.batch-runs/exaflop-<run_id>/checkpoint.md`
- `.batch-runs/exaflop-<run_id>/adversarial-review.md` (append-only, all cycles)
- `.batch-runs/exaflop-<run_id>/personas/<name>/proposals/` — every proposal the persona emitted
- `.batch-runs/exaflop-<run_id>/critiques/loop-<n>/` — per-cycle cross-critique JSON
- `.batch-runs/exaflop-<run_id>/branches/<persona>/` — worktree state per branch
- `.batch-runs/exaflop-<run_id>/evidence/` — same evidence bar as /gigaprompt

## Adversarial-review fallback chain

```
1. /codex:adversarial-review --effort max --write
2. claude -p --model claude-opus-4-7[1m] --permission-mode acceptEdits
     < adversarial-review-prompt.md
3. claude -p --model mythos-1M (if available) with effort max
4. Hard stop + surface
```

No silent degradation. Each fallback's result is tagged in `adversarial-review.md` with which runtime produced it.

## Output contract

On clean exit:
- Merged branch is current HEAD.
- `adversarial-review.md` has final "CONSENSUS REACHED" entry with vote tally.
- Tearsheet generated at `.batch-runs/exaflop-<run_id>/tearsheet.html`.
- All persona transcripts archived.

On hard stop:
- Nothing merged.
- Current leader proposal surfaced with rationale.
- Partial state preserved for user to continue manually.

## Anti-patterns

- Firing exaflop on tasks `/gigaprompt --lite` would have handled.
- Running with all personas at T=0.4 (kills the diversity the skill exists for).
- Skipping Phase 2 cross-critique (the filter that makes musician-quant safe).
- Silent fallback to 2/4 consensus when 4/4 doesn't converge (change the threshold explicitly or don't ship).

## References

- `references/flow.md` — mechanical details per phase
- `references/personas/ml-expert.md` — karpathy-style system prompt
- `references/personas/engineer.md` — rigorous engineer system prompt
- `references/personas/musician-quant.md` — lateral-framing system prompt
- `references/critique-format.md` — structured cross-critique JSON schema
- `references/budget-guards.md` — hard-stop semantics and archiving

## Scripts

- `scripts/orchestrate.sh` — main entry point; runs the full flow
- `scripts/spawn-persona.sh` — spawns one persona subprocess with correct temp/top_k
- `scripts/consensus-check.sh` — tallies votes from personas + adversarial reviewer
- `scripts/adversarial-chain.sh` — runs codex → opus → mythos fallback chain
