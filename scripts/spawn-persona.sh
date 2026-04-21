#!/usr/bin/env bash
# spawn-persona: launch one persona subprocess with the persona's configured
# temperature / top_k / top_p / model / effort. Reads sampling config from
# references/personas/<persona>.md YAML frontmatter.
#
# Usage: spawn-persona.sh <persona> <input-file> <output-file>
#          [--mode propose|critique|revise]
#          [--peer-proposals <dir>]
#          [--prior-proposal <file>]
#          [--adversarial <file>]
#
# Writes: output file with the persona's response; stdout gets the path.

set -euo pipefail

PERSONA="${1:?'persona name required'}"
INPUT_FILE="${2:?'input file required'}"
OUTPUT_FILE="${3:?'output file required'}"
shift 3

MODE="propose"
PEER_PROPOSALS=""
PRIOR_PROPOSAL=""
ADVERSARIAL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)             MODE="$2"; shift 2 ;;
    --peer-proposals)   PEER_PROPOSALS="$2"; shift 2 ;;
    --prior-proposal)   PRIOR_PROPOSAL="$2"; shift 2 ;;
    --adversarial)      ADVERSARIAL="$2"; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

SKILL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PERSONA_FILE="${SKILL_ROOT}/references/personas/${PERSONA}.md"

if [[ ! -f "$PERSONA_FILE" ]]; then
  echo "error: persona not found: ${PERSONA} (looked in ${PERSONA_FILE})" >&2
  exit 2
fi

# Extract frontmatter
extract_field() {
  local field="$1"
  awk -v f="$field" '
    /^---$/ { fm = !fm; next }
    fm && $0 ~ "^"f":" {
      sub("^"f":[[:space:]]*", "", $0)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
      print
      exit
    }
  ' "$PERSONA_FILE"
}

TEMP="$(extract_field temperature)"
TOP_P="$(extract_field top_p)"
TOP_K="$(extract_field top_k)"
MODEL="$(extract_field model)"
EFFORT="$(extract_field effort)"

# System prompt = everything after the second '---' in the persona file
SYSTEM_PROMPT="$(awk '/^---$/ { fm++; next } fm >= 2' "$PERSONA_FILE")"

# Build mode-specific user prompt
case "$MODE" in
  propose)
    USER_PROMPT="Goal:
$(cat "$INPUT_FILE")

Produce a proposal in the format specified in your system prompt."
    ;;
  critique)
    if [[ -z "$PEER_PROPOSALS" ]]; then
      echo "error: --peer-proposals required for critique mode" >&2
      exit 2
    fi
    PEER_TEXT=""
    for peer_dir in "$PEER_PROPOSALS"/*; do
      peer_name="$(basename "$peer_dir")"
      [[ "$peer_name" == "$PERSONA" ]] && continue
      latest_proposal="$(ls -1t "$peer_dir"/proposals/*.md 2>/dev/null | head -1)"
      [[ -f "$latest_proposal" ]] || continue
      PEER_TEXT+="## Proposal from ${peer_name}

$(cat "$latest_proposal")

---
"
    done
    USER_PROMPT="Your own proposal (do not critique this):
$(cat "$INPUT_FILE")

Peer proposals to critique:
${PEER_TEXT}

For each peer proposal, output a structured JSON critique. For each claim,
output one of {agree, disagree, unclear} with a one-sentence reason.

Format:
\`\`\`json
{
  \"critiques\": [
    {
      \"peer\": \"<name>\",
      \"claims\": [
        {\"claim\": \"<brief quote>\", \"verdict\": \"agree|disagree|unclear\", \"reason\": \"...\"}
      ]
    }
  ]
}
\`\`\`"
    ;;
  revise)
    USER_PROMPT="Your prior proposal:
$(cat "$PRIOR_PROPOSAL" 2>/dev/null || echo '(none)')

Adversarial review findings (all cycles, append-only):
$(cat "$ADVERSARIAL" 2>/dev/null || echo '(none)')

Revise your proposal to address the adversarial findings. Keep the format
from your system prompt. Do NOT abandon your perspective — your role in
the consortium is to represent your framing. Integrate the adversarial
findings only where they show the framing itself was incomplete, not
merely where they prefer a different framing."
    ;;
  *)
    echo "unknown mode: ${MODE}" >&2
    exit 2
    ;;
esac

# Check for claude CLI
if ! command -v claude >/dev/null 2>&1; then
  echo "error: claude CLI not on PATH; required for persona spawning" >&2
  exit 1
fi

# Compose the claude -p call.
# Note: claude CLI does not currently expose direct temperature/top_k flags in
# the public interface; we pass the sampling hint in the prompt and the model
# as --model. If the CLI grows direct sampling flags later, wire them in here.
TMP_PROMPT="$(mktemp -t exaflop-persona.XXXXXX)"
trap 'rm -f "$TMP_PROMPT"' EXIT

{
  echo "<SYSTEM>"
  echo "$SYSTEM_PROMPT"
  echo ""
  echo "Sampling hints (advisory; enforce if your runtime supports it):"
  echo "  temperature: ${TEMP}"
  [[ -n "$TOP_P" && "$TOP_P" != "null" ]] && echo "  top_p: ${TOP_P}"
  [[ -n "$TOP_K" && "$TOP_K" != "null" ]] && echo "  top_k: ${TOP_K}"
  echo "  effort: ${EFFORT}"
  echo "</SYSTEM>"
  echo ""
  echo "<USER>"
  echo "$USER_PROMPT"
  echo "</USER>"
} > "$TMP_PROMPT"

# Invoke fresh claude
mkdir -p "$(dirname "$OUTPUT_FILE")"
claude -p \
  --model "${MODEL:-claude-opus-4-7[1m]}" \
  --permission-mode acceptEdits \
  < "$TMP_PROMPT" \
  > "$OUTPUT_FILE" 2>&1

echo "$OUTPUT_FILE"
