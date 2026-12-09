#!/usr/bin/env bash
# -----------------------------------------------------------------
# scripts/analyze-poll.sh
# Analyses poll.log and produces the zero-downtime verdict.
# -----------------------------------------------------------------
set -euo pipefail

LOG="${1:-../evidences/zero-downtime-poll.log}"

if [[ ! -f "$LOG" ]]; then
  echo "ERROR: $LOG not found" >&2
  exit 1
fi

TOTAL=$(grep -v '^#' "$LOG" | wc -l | tr -d ' ')
FAILS=$(grep -v '^#' "$LOG" | awk '$2 != "200"' | wc -l | tr -d ' ')
MIN_TS=$(grep -v '^#' "$LOG" | head -1 | awk '{print $1}')
MAX_TS=$(grep -v '^#' "$LOG" | tail -1 | awk '{print $1}')

echo "=========================================="
echo " ZERO-DOWNTIME VERDICT"
echo "=========================================="
echo "Log file      : $LOG"
echo "Window        : $MIN_TS → $MAX_TS"
echo "Total requests: $TOTAL"
echo "Non-200       : $FAILS"
echo "------------------------------------------"

if [[ "$FAILS" -eq 0 ]]; then
  echo "✅ RESULT: ZERO DOWNTIME — all $TOTAL requests returned 200"
  exit 0
else
  echo "❌ RESULT: DOWNTIME DETECTED — $FAILS of $TOTAL requests failed"
  echo ""
  echo "Failure details:"
  grep -v '^#' "$LOG" | awk '$2 != "200" {print "  Line " NR ": " $0}'
  exit 1
fi