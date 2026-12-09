#!/usr/bin/env bash
# -----------------------------------------------------------------
# scripts/poll-production.sh
# Continuous polling of the production endpoint during a swap.
# Writes timestamped status codes to poll.log.
#
# Usage:
#   ./poll-production.sh <url> [interval_seconds] [output_file]
#
# Example:
#   ./poll-production.sh https://quicktill-app.azurewebsites.net/health/ready 1 poll.log
# -----------------------------------------------------------------
set -euo pipefail

URL="${1:?Usage: $0 <url> [interval_seconds] [output_file]}"
INTERVAL="${2:-1}"
OUTPUT="${3:-poll.log}"

# Write header
echo "# Polling started at $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$OUTPUT"
echo "# Target: $URL" >> "$OUTPUT"
echo "# Interval: ${INTERVAL}s" >> "$OUTPUT"
echo "# Format: ISO8601_TIMESTAMP HTTP_STATUS RESPONSE_TIME_MS" >> "$OUTPUT"

echo "Polling $URL every ${INTERVAL}s → $OUTPUT"
echo "Press Ctrl+C to stop."

COUNT=0
FAIL=0

while true; do
  TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # Capture status and timing in a single curl call
  RESULT=$(curl -s -o /dev/null -w "%{http_code} %{time_total}" --max-time 5 "$URL" 2>/dev/null || echo "000 0")
  STATUS=$(echo "$RESULT" | awk '{print $1}')
  TIME_MS=$(echo "$RESULT" | awk '{printf "%.0f", $2 * 1000}')

  echo "$TS $STATUS $TIME_MS" >> "$OUTPUT"
  COUNT=$((COUNT + 1))

  if [ "$STATUS" != "200" ]; then
    FAIL=$((FAIL + 1))
    echo "[$TS] ⚠ NON-200: $STATUS (${TIME_MS}ms)"
  fi

  sleep "$INTERVAL"
done