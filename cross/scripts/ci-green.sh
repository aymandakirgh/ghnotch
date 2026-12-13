#!/usr/bin/env bash
# Exit 0 only if the latest "Cross" workflow run for the current HEAD concluded success, and, when
# asked, the named jobs succeeded and enough artifacts exist. Prints the run URL.
#   --wait           watch a running (or not yet created) run to the end
#   --jobs a,b       require every job whose name starts with a or b to be successful
#   --artifacts N    require at least N artifacts on the run
set -euo pipefail
cd "$(dirname "$0")/.."

WAIT=0
JOBS=""
ARTIFACTS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --wait) WAIT=1 ;;
    --jobs) JOBS="${2:?--jobs needs a list}"; shift ;;
    --artifacts) ARTIFACTS="${2:?--artifacts needs a number}"; shift ;;
    *) echo "usage: ci-green.sh [--wait] [--jobs oracle,build] [--artifacts N]" >&2; exit 64 ;;
  esac
  shift
done

SHA="$(git rev-parse HEAD)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"

latest_run() {
  gh run list --workflow Cross --branch "$BRANCH" --commit "$SHA" --limit 1 \
    --json databaseId,status,conclusion,url \
    --jq 'if length == 0 then "" else .[0] | "\(.databaseId)\t\(.status)\t\(.conclusion)\t\(.url)" end'
}

ID=""; STATUS=""; CONCLUSION=""; URL=""
IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)" || true

if [ -z "$ID" ] && [ "$WAIT" = 1 ]; then
  echo "no Cross run for ${SHA:0:7} on $BRANCH yet; waiting for one to appear" >&2
  for _ in $(seq 1 30); do
    sleep 10
    IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)" || true
    [ -n "$ID" ] && break
  done
fi

if [ -z "$ID" ]; then
  echo "no Cross run found for ${SHA:0:7} on $BRANCH (pushed? paths filter matched?)" >&2
  exit 1
fi

echo "$URL"

if [ "$STATUS" != "completed" ] && [ "$WAIT" = 1 ]; then
  gh run watch "$ID" --interval 20 >/dev/null || true
  IFS=$'\t' read -r ID STATUS CONCLUSION URL <<<"$(latest_run)" || true
fi

fail=0
if [ "$STATUS" != "completed" ]; then
  echo "Cross not finished for ${SHA:0:7}: status=$STATUS" >&2
  exit 1
fi

if [ -n "$JOBS" ]; then
  jobs_tsv="$(gh run view "$ID" --json jobs --jq '.jobs[] | "\(.name)\t\(.conclusion)"')"
  IFS=',' read -r -a wanted <<<"$JOBS"
  for w in "${wanted[@]}"; do
    found=0
    while IFS=$'\t' read -r name concl; do
      case "$name" in
        "$w"|"$w "*)
          found=$((found + 1))
          if [ "$concl" != "success" ]; then
            echo "job '$name': ${concl:-none}" >&2
            fail=1
          fi
          ;;
      esac
    done <<<"$jobs_tsv"
    if [ "$found" = 0 ]; then
      echo "no job matching '$w' in run $ID" >&2
      fail=1
    fi
  done
else
  if [ "$CONCLUSION" != "success" ]; then
    echo "Cross conclusion: ${CONCLUSION:-none}" >&2
    fail=1
  fi
fi

if [ -n "$ARTIFACTS" ]; then
  count="$(gh api "repos/$REPO/actions/runs/$ID/artifacts" --jq '[.artifacts[] | select(.expired | not)] | length')"
  if [ "$count" -lt "$ARTIFACTS" ]; then
    echo "artifacts: $count, wanted at least $ARTIFACTS" >&2
    fail=1
  fi
fi

if [ "$fail" = 0 ]; then
  echo "Cross green for ${SHA:0:7} on $BRANCH"
  exit 0
fi
echo "Cross not green for ${SHA:0:7} on $BRANCH" >&2
exit 1
