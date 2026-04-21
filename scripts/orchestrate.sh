#!/usr/bin/env bash
# exaflop orchestrator — runs the full consortium flow end-to-end.
#
# Usage: orchestrate.sh <goal-file> [--personas <csv>] [--max-loops <n>]
#                        [--budget-tokens <n>] [--budget-minutes <n>]
#                        [--worktree-cap <n>] [--dry-run]
#
# Emits all state to .batch-runs/exaflop-<run_id>/ — same scheme as /gigaprompt.

set -euo pipefail

GOAL_FILE="${1:?'usage: orchestrate.sh <goal-file> [...]'}"
shift

# Defaults
PERSONAS="ml-expert,engineer,musician-quant"
MAX_LOOPS=8
AGREEMENT_THRESHOLD=4
BUDGET_TOKENS=2000000
BUDGET_MINUTES=120
WORKTREE_CAP=15
ADVERSARIAL_RUNTIME="codex"
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --personas)              PERSONAS="$2"; shift 2 ;;
    --max-loops)             MAX_LOOPS="$2"; shift 2 ;;
    --agreement-threshold)   AGREEMENT_THRESHOLD="$2"; shift 2 ;;
    --budget-tokens)         BUDGET_TOKENS="$2"; shift 2 ;;
    --budget-minutes)        BUDGET_MINUTES="$2"; shift 2 ;;
    --worktree-cap)          WORKTREE_CAP="$2"; shift 2 ;;
    --adversarial-runtime)   ADVERSARIAL_RUNTIME="$2"; shift 2 ;;
    --dry-run)               DRY_RUN=1; shift ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

if [[ ! -f "$GOAL_FILE" ]]; then
  echo "error: goal file not found: $GOAL_FILE" >&2
  exit 2
fi

# Run ID
ISO_TS="$(date -u +%Y%m%dT%H%M%SZ)"
RUN_ID="$(date -u +%Y%m%d)-exaflop-$(openssl rand -hex 2 2>/dev/null || echo $$)"
RUN_DIR=".batch-runs/exaflop-${RUN_ID}"
mkdir -p "$RUN_DIR"/{personas,critiques,branches,evidence,partial}

# Write initial state
{
  echo "# exaflop run ${RUN_ID}"
  echo "# started: ${ISO_TS}"
  echo "# personas: ${PERSONAS}"
  echo "# max_loops: ${MAX_LOOPS}"
  echo "# budget_tokens: ${BUDGET_TOKENS}"
  echo "# budget_minutes: ${BUDGET_MINUTES}"
  echo "# goal:"
  cat "$GOAL_FILE"
} > "$RUN_DIR/checkpoint.md"

# Initialize adversarial-review.md (append-only from here on)
touch "$RUN_DIR/adversarial-review.md"

# Budget ledger
echo '{"tokens": 0, "start_ts": "'${ISO_TS}'"}' > "$RUN_DIR/budget.json"

banner() {
  cat <<BANNER
── exaflop ───────────────────────────────────
run_id        : ${RUN_ID}
goal_file     : ${GOAL_FILE}
personas      : ${PERSONAS}
max_loops     : ${MAX_LOOPS}
agreement     : ${AGREEMENT_THRESHOLD}
budget        : ${BUDGET_TOKENS} tokens / ${BUDGET_MINUTES} min
worktree_cap  : ${WORKTREE_CAP}
state_dir     : ${RUN_DIR}
dry_run       : ${DRY_RUN}
──────────────────────────────────────────────
BANNER
}

banner

if [[ "$DRY_RUN" == "1" ]]; then
  echo "[dry-run] would spawn personas and run consortium flow"
  echo "[dry-run] state dir: ${RUN_DIR}"
  exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Phase 1: spawn personas in parallel
echo "[phase-1] spawning personas: ${PERSONAS}"
PERSONA_PIDS=()
IFS=',' read -ra PERSONA_ARR <<< "$PERSONAS"
for p in "${PERSONA_ARR[@]}"; do
  persona_dir="${RUN_DIR}/personas/${p}"
  mkdir -p "${persona_dir}/proposals"
  "${SCRIPT_DIR}/spawn-persona.sh" \
    "$p" "$GOAL_FILE" "${persona_dir}/proposals/loop-1.md" \
    > "${persona_dir}/stdout.log" 2> "${persona_dir}/stderr.log" &
  PERSONA_PIDS+=($!)
  echo "[phase-1]   spawned ${p} pid=$!"
done

# Wait for all persona subprocesses
for pid in "${PERSONA_PIDS[@]}"; do
  wait "$pid" || echo "[phase-1] persona pid=${pid} exited non-zero" >&2
done

# Budget check after Phase 1 — stub; real implementation would sum token usage
# from each persona's stdout.log (claude -p emits usage info).
# For now, continue.

# Loop Phases 2–5 until consensus or max-loops
LOOP=1
while [[ $LOOP -le $MAX_LOOPS ]]; do
  echo ""
  echo "[loop-${LOOP}] ============================================"

  # Phase 2: cross-critique
  echo "[loop-${LOOP}] phase-2 cross-critique"
  critique_dir="${RUN_DIR}/critiques/loop-${LOOP}"
  mkdir -p "$critique_dir"
  for p in "${PERSONA_ARR[@]}"; do
    "${SCRIPT_DIR}/spawn-persona.sh" \
      "$p" \
      "${RUN_DIR}/personas/${p}/proposals/loop-${LOOP}.md" \
      "${critique_dir}/${p}-critique.json" \
      --mode critique \
      --peer-proposals "${RUN_DIR}/personas" \
      > "${critique_dir}/${p}-stdout.log" 2>&1 &
  done
  wait

  # Phase 3: batch-create-eval per proposal (stub — would spawn /batch-create-eval
  # subprocesses per branch in a real implementation)
  echo "[loop-${LOOP}] phase-3 batch-create-eval per proposal (stub)"

  # Phase 4: adversarial review
  echo "[loop-${LOOP}] phase-4 adversarial review (${ADVERSARIAL_RUNTIME})"
  "${SCRIPT_DIR}/adversarial-chain.sh" \
    --runtime "$ADVERSARIAL_RUNTIME" \
    --scope "${RUN_DIR}/personas,${RUN_DIR}/branches" \
    --append-to "${RUN_DIR}/adversarial-review.md" \
    --loop "$LOOP" \
    || {
      echo "[loop-${LOOP}] adversarial chain failed — archiving and hard-stopping" >&2
      cp -R "$RUN_DIR" "$RUN_DIR/partial/"
      exit 1
    }

  # Phase 5: consensus check
  echo "[loop-${LOOP}] phase-5 consensus check"
  if "${SCRIPT_DIR}/consensus-check.sh" \
       --critiques "$critique_dir" \
       --adversarial "${RUN_DIR}/adversarial-review.md" \
       --threshold "$AGREEMENT_THRESHOLD"; then
    echo "[loop-${LOOP}] CONSENSUS REACHED"
    echo ""
    echo "## CONSENSUS REACHED — loop ${LOOP} — $(date -u +%Y%m%dT%H%M%SZ)" \
      >> "${RUN_DIR}/adversarial-review.md"
    break
  else
    echo "[loop-${LOOP}] no consensus; injecting findings and looping"
    LOOP=$((LOOP + 1))
    # Prepare next-loop proposals by re-spawning personas with adversarial findings
    for p in "${PERSONA_ARR[@]}"; do
      "${SCRIPT_DIR}/spawn-persona.sh" \
        "$p" "$GOAL_FILE" \
        "${RUN_DIR}/personas/${p}/proposals/loop-${LOOP}.md" \
        --mode revise \
        --prior-proposal "${RUN_DIR}/personas/${p}/proposals/loop-$((LOOP-1)).md" \
        --adversarial "${RUN_DIR}/adversarial-review.md" \
        > "${RUN_DIR}/personas/${p}/stdout-loop-${LOOP}.log" 2>&1 &
    done
    wait
  fi

  # Budget guard — stub
  if [[ $LOOP -gt $MAX_LOOPS ]]; then
    echo "[hard-stop] max-loops exceeded without consensus" >&2
    cp -R "$RUN_DIR" "$RUN_DIR/partial/"
    exit 1
  fi
done

echo ""
echo "[done] exaflop run ${RUN_ID} complete"
echo "[done] state: ${RUN_DIR}"
echo "[done] adversarial review: ${RUN_DIR}/adversarial-review.md"

exit 0
