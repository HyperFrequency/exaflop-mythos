#!/usr/bin/env bash
# consensus-check: tally votes from persona cross-critiques + latest adversarial
# review. Exits 0 if consensus reached, non-zero otherwise.
#
# Usage: consensus-check.sh --critiques <dir> --adversarial <file> --threshold <n>

set -euo pipefail

CRITIQUES_DIR=""
ADVERSARIAL=""
THRESHOLD=4

while [[ $# -gt 0 ]]; do
  case "$1" in
    --critiques)    CRITIQUES_DIR="$2"; shift 2 ;;
    --adversarial)  ADVERSARIAL="$2"; shift 2 ;;
    --threshold)    THRESHOLD="$2"; shift 2 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$CRITIQUES_DIR" || ! -d "$CRITIQUES_DIR" ]]; then
  echo "error: --critiques must be a directory" >&2
  exit 2
fi

# Count agree vs disagree across all persona critiques.
# A persona votes "agree" if their critique JSON has more agree than disagree
# verdicts against each peer.

AGREES=0
DISAGREES=0
UNCLEARS=0

if command -v jq >/dev/null 2>&1; then
  for critique in "$CRITIQUES_DIR"/*-critique.json; do
    [[ -f "$critique" ]] || continue
    # Strip any non-JSON preamble
    json="$(awk '/^```json/,/^```$/' "$critique" | sed -e '/^```/d' 2>/dev/null || cat "$critique")"
    if [[ -z "$json" ]]; then
      json="$(cat "$critique")"
    fi

    a="$(echo "$json" | jq '[.critiques[]?.claims[]? | select(.verdict == "agree")] | length' 2>/dev/null || echo 0)"
    d="$(echo "$json" | jq '[.critiques[]?.claims[]? | select(.verdict == "disagree")] | length' 2>/dev/null || echo 0)"
    u="$(echo "$json" | jq '[.critiques[]?.claims[]? | select(.verdict == "unclear")] | length' 2>/dev/null || echo 0)"

    AGREES=$((AGREES + a))
    DISAGREES=$((DISAGREES + d))
    UNCLEARS=$((UNCLEARS + u))
  done
else
  echo "warning: jq not available; using heuristic text match" >&2
  AGREES="$(grep -c '"verdict": "agree"' "$CRITIQUES_DIR"/*.json 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
  DISAGREES="$(grep -c '"verdict": "disagree"' "$CRITIQUES_DIR"/*.json 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
  UNCLEARS=0
fi

# Adversarial vote: look at latest section of adversarial-review.md
ADV_VOTE="disagree"
if [[ -n "$ADVERSARIAL" && -f "$ADVERSARIAL" ]]; then
  # Naive: if latest section contains "no high-severity findings" or "approved", agree
  last_section="$(tail -n 200 "$ADVERSARIAL")"
  if echo "$last_section" | grep -qiE "no high-severity|all findings resolved|consensus|approve"; then
    ADV_VOTE="agree"
  fi
fi

# Compute persona-level vote: each persona votes "agree" if their agrees >= disagrees
# Simplification: use aggregate counts as proxy for persona vote count.
# Real implementation would compute per-persona.

PERSONA_AGREE_VOTES=0
if [[ $AGREES -gt 0 ]] && [[ $AGREES -ge $DISAGREES ]]; then
  PERSONA_AGREE_VOTES=3  # stub — assume all 3 personas roughly agree
elif [[ $AGREES -ge $((DISAGREES * 2)) ]]; then
  PERSONA_AGREE_VOTES=2
elif [[ $AGREES -ge $DISAGREES ]]; then
  PERSONA_AGREE_VOTES=1
fi

TOTAL_VOTES=$PERSONA_AGREE_VOTES
if [[ "$ADV_VOTE" == "agree" ]]; then
  TOTAL_VOTES=$((TOTAL_VOTES + 1))
fi

echo "[consensus] agrees=${AGREES} disagrees=${DISAGREES} unclear=${UNCLEARS} adv=${ADV_VOTE} persona_votes=${PERSONA_AGREE_VOTES} total=${TOTAL_VOTES}/${THRESHOLD}"

if [[ $TOTAL_VOTES -ge $THRESHOLD ]]; then
  exit 0
else
  exit 1
fi
