#!/bin/bash
# Exit 0 only if the latest "CI" workflow run for the current HEAD sha on the
# current branch concluded success. Prints the run URL.
# --wait: if the run is still going (or not yet created), watch it to the end.
# Usage: tools/ci-green.sh [--wait]
set -euo pipefail
cd "$(dirname "$0")/.."

WAIT=0
[ "${1:-}" = "--wait" ] && WAIT=1

SHA="$(git rev-parse HEAD)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"

latest_run() {
  gh run list --workflow CI --branch "$BRANCH" --commit "$SHA" --limit 1 \
    --json databaseId,status,conclusion,url \
    --jq 'if length == 0 then "" else .[0] | "\(.databaseId)\t\(.status)\t\(.conclusion)\t\(.url)" end'
}

IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)"

if [ -z "${ID:-}" ] && [ "$WAIT" = 1 ]; then
  echo "no CI run for ${SHA:0:7} on $BRANCH yet; waiting for one to appear" >&2
  for _ in $(seq 1 30); do
    sleep 10
    IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)"
    [ -n "${ID:-}" ] && break
  done
fi

if [ -z "${ID:-}" ]; then
  echo "no CI run found for ${SHA:0:7} on $BRANCH (pushed?)" >&2
  exit 1
fi

echo "$URL"

if [ "$STATUS" != "completed" ] && [ "$WAIT" = 1 ]; then
  gh run watch "$ID" --exit-status >/dev/null || true
  IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)"
fi

if [ "$STATUS" = "completed" ] && [ "$CONCLUSION" = "success" ]; then
  echo "CI green for ${SHA:0:7} on $BRANCH"
  exit 0
fi
echo "CI not green for ${SHA:0:7} on $BRANCH: status=$STATUS conclusion=${CONCLUSION:-none}" >&2
exit 1
