#!/usr/bin/env bash
# adversarial-chain: run adversarial review with fallback chain.
# Priority: codex → opus-4-7[1m] → mythos-1M → hard-stop.
#
# Usage: adversarial-chain.sh --runtime <codex|opus|mythos> --scope <csv-dirs>
#                              --append-to <file> --loop <n>

set -euo pipefail

RUNTIME="codex"
SCOPE=""
APPEND_TO=""
LOOP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --runtime)     RUNTIME="$2"; shift 2 ;;
    --scope)       SCOPE="$2"; shift 2 ;;
    --append-to)   APPEND_TO="$2"; shift 2 ;;
    --loop)        LOOP="$2"; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$APPEND_TO" ]] || { echo "error: --append-to required" >&2; exit 2; }

ISO_TS="$(date -u +%Y%m%dT%H%M%SZ)"

write_header() {
  local runtime="$1"
  cat >> "$APPEND_TO" <<HEADER

## Adversarial review — loop ${LOOP} — ${ISO_TS} — runtime=${runtime}

HEADER
}

try_codex() {
  # Uses the /codex:adversarial-review command if codex plugin is installed.
  if [[ -x "${CLAUDE_PLUGIN_ROOT:-/does-not-exist}/scripts/codex-companion.mjs" ]]; then
    write_header "codex"
    # Real integration: route through codex-companion with a task describing
    # the scope and append output. Stub here.
    echo "(codex review stub — would invoke codex-companion with scope: ${SCOPE})" >> "$APPEND_TO"
    return 0
  fi
  return 1
}

try_opus() {
  if ! command -v claude >/dev/null 2>&1; then
    return 1
  fi
  write_header "opus-4-7[1m]"
  local tmp_prompt
  tmp_prompt="$(mktemp -t exaflop-adv.XXXXXX)"
  trap 'rm -f "$tmp_prompt"' RETURN

  cat > "$tmp_prompt" <<PROMPT
You are performing an adversarial review at maximum reasoning effort.
Scope (comma-separated directories): ${SCOPE}

Read the state in those directories. Identify:
1. High-severity issues (anything that violates the evidence bar or safety).
2. Medium-severity issues (design weaknesses, ungrounded assumptions).
3. Low-severity issues (polish, minor correctness).

For each issue, quote the exact file+line or section. Rank by severity.

End with one of:
- "NO HIGH-SEVERITY FINDINGS; I APPROVE"
- "HIGH-SEVERITY FINDINGS REMAIN"

Do not hedge. Do not suggest improvements beyond what's necessary.
PROMPT

  claude -p \
    --model "claude-opus-4-7[1m]" \
    --permission-mode acceptEdits \
    < "$tmp_prompt" \
    >> "$APPEND_TO" 2>&1 || return 1
  return 0
}

try_mythos() {
  if ! command -v claude >/dev/null 2>&1; then
    return 1
  fi
  write_header "mythos-1M"
  # Same prompt shape; mythos model name is placeholder — adjust per deployment.
  local tmp_prompt
  tmp_prompt="$(mktemp -t exaflop-adv.XXXXXX)"
  trap 'rm -f "$tmp_prompt"' RETURN
  echo "Adversarial review at max effort. Scope: ${SCOPE}. Rank issues by severity; end with APPROVE or FINDINGS REMAIN." > "$tmp_prompt"

  claude -p \
    --model "mythos-1M" \
    --permission-mode acceptEdits \
    < "$tmp_prompt" \
    >> "$APPEND_TO" 2>&1 || return 1
  return 0
}

case "$RUNTIME" in
  codex)
    try_codex && exit 0
    echo "[adv-chain] codex unavailable, falling through to opus" >&2
    try_opus && exit 0
    echo "[adv-chain] opus unavailable, falling through to mythos" >&2
    try_mythos && exit 0
    ;;
  opus)
    try_opus && exit 0
    echo "[adv-chain] opus failed, falling through to mythos" >&2
    try_mythos && exit 0
    ;;
  mythos)
    try_mythos && exit 0
    ;;
esac

echo "[adv-chain] all adversarial runtimes failed — hard-stop" >&2
exit 1
