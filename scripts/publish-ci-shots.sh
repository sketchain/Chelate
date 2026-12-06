#!/usr/bin/env bash
# Publishes UI test results to the orphan branch `ci-shots`, so they can be read with a plain
# `git fetch` (no Actions API / artifact access needed).
#
#   scripts/publish-ci-shots.sh start               marks the run as running
#   scripts/publish-ci-shots.sh finish <outcome>    screenshots + summary (outcome of the test step)
#   scripts/publish-ci-shots.sh fallback <result>   for every shard in $SHARDS that never published a
#                                                   summary: marks it as error (job crashed / timed out)
#
# Layout of the branch (always a single commit, force-pushed, so it never grows):
#   INDEX.md                                  newest runs first
#   latest/<branch>                           path of the newest run of that branch
#   runs/<branch>/<sha>-r<run>-a<attempt>/<shard>/   (one shard per CI job)
#     STATUS                                  running | passed | failed | error
#     summary.md / summary.json               per-test results, failure messages, log excerpts
#     shots/*.jpg                             screenshots (JPEG, long side 1600 px)
#     logs/*.txt                              text attachments of the UI tests (tour logs)
#     xcodebuild-tail.log                     last lines of the xcodebuild output
#
# Keeps the newest 2 runs per branch and 8 runs overall (a run keeps all its shards).
#
# Environment: GITHUB_TOKEN, GITHUB_REPOSITORY, BRANCH, SHA (short), RUN_ID, RUN_NUMBER,
# RUN_ATTEMPT, SHARD (start / finish) or SHARDS (fallback, space separated), and for finish:
# SHOTS_DIR, LOGS_DIR, RESULT_BUNDLE, BUILD_LOG.
set -euo pipefail

MODE="${1:?start|finish|fallback}"
OUTCOME="${2:-}"
: "${GITHUB_TOKEN:?}" "${GITHUB_REPOSITORY:?}" "${BRANCH:?}" "${SHA:?}" "${RUN_ID:?}" "${RUN_NUMBER:?}" "${RUN_ATTEMPT:=1}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SAFE_BRANCH="$(echo "$BRANCH" | sed 's#/#__#g; s#[^A-Za-z0-9._-]#-#g')"
RUN_DIR="runs/$SAFE_BRANCH/$SHA-r$RUN_NUMBER-a$RUN_ATTEMPT"
SHARD="${SHARD:-all}"
SHARD_DIR="$RUN_DIR/$SHARD"
RUN_URL="https://github.com/$GITHUB_REPOSITORY/actions/runs/$RUN_ID"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/run"

case "$MODE" in
  start)
    echo running > "$STAGE/run/STATUS"
    printf '# %s @ %s (%s)\n\nrunning since %s\n\n%s\n' "$BRANCH" "$SHA" "$SHARD" "$NOW" "$RUN_URL" > "$STAGE/run/summary.md"
    ;;
  finish)
    : "${SHOTS_DIR:?}" "${RESULT_BUNDLE:?}" "${BUILD_LOG:?}"
    mkdir -p "$STAGE/run/shots" "$STAGE/run/logs"
    if [ -d "$SHOTS_DIR" ]; then
      for png in "$SHOTS_DIR"/*.png; do
        [ -e "$png" ] || continue
        name="$(basename "$png" .png)"
        if command -v sips >/dev/null; then
          sips -s format jpeg -s formatOptions 72 -Z 1600 "$png" --out "$STAGE/run/shots/$name.jpg" >/dev/null
        else
          cp "$png" "$STAGE/run/shots/$name.png"
        fi
      done
    fi
    if [ -n "${LOGS_DIR:-}" ] && [ -d "$LOGS_DIR" ]; then
      cp "$LOGS_DIR"/* "$STAGE/run/logs/" 2>/dev/null || true
    fi
    if [ -f "$BUILD_LOG" ]; then tail -n 400 "$BUILD_LOG" > "$STAGE/run/xcodebuild-tail.log"; fi
    python3 "$ROOT/scripts/ci-summary.py" \
      --result "$RESULT_BUNDLE" --log "$BUILD_LOG" --outcome "$OUTCOME" \
      --branch "$BRANCH" --sha "$SHA" --shard "$SHARD" --url "$RUN_URL" \
      --shots "$STAGE/run/shots" --logs "$STAGE/run/logs" --out "$STAGE/run"
    ;;
  fallback)
    ;;
  *) echo "unknown mode $MODE" >&2; exit 2 ;;
esac

WORK="$(mktemp -d)"
cd "$WORK"
git init -q
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git remote add origin "${CI_SHOTS_REMOTE:-https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}.git}"

for attempt in 1 2 3 4 5 6; do
  base=""
  find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
  if git fetch -q --depth=1 origin ci-shots 2>/dev/null; then
    base="$(git rev-parse FETCH_HEAD)"
    git read-tree --reset -u FETCH_HEAD
  fi

  if [ "$MODE" = fallback ]; then
    missing=0
    for shard in ${SHARDS:-all}; do
      [ -f "$RUN_DIR/$shard/summary.json" ] && continue
      missing=1
      mkdir -p "$RUN_DIR/$shard"
      echo error > "$RUN_DIR/$shard/STATUS"
      printf '# %s @ %s (%s)\n\n**error**: the job ended (run result `%s`) without publishing results (crash, timeout, cancel, or the publish step failed).\n\n%s\n' \
        "$BRANCH" "$SHA" "$shard" "$OUTCOME" "$RUN_URL" > "$RUN_DIR/$shard/summary.md"
    done
    if [ "$missing" = 0 ]; then
      echo "every shard published a summary, nothing to do"
      exit 0
    fi
  else
    rm -rf "$SHARD_DIR"
    mkdir -p "$RUN_DIR"
    cp -R "$STAGE/run" "$SHARD_DIR"
  fi
  echo "$NOW" > "$RUN_DIR/.time"
  mkdir -p latest
  echo "$RUN_DIR" > "latest/$SAFE_BRANCH"

  # Retention: newest 2 per branch, newest 8 overall (by .time).
  python3 - <<'PY'
import pathlib, shutil
runs = []
for t in pathlib.Path("runs").glob("*/*/.time"):
    runs.append((t.read_text().strip(), t.parent))
runs.sort(reverse=True)
per_branch, kept = {}, 0
for stamp, run in runs:
    branch = run.parent.name
    per_branch[branch] = per_branch.get(branch, 0) + 1
    if per_branch[branch] > 2 or kept >= 8:
        shutil.rmtree(run)
    else:
        kept += 1
for branch in pathlib.Path("runs").glob("*"):
    if branch.is_dir() and not any(branch.iterdir()):
        branch.rmdir()
lines = ["# ci-shots", "", "| time | branch | run | status |", "| --- | --- | --- | --- |"]
for stamp, run in runs:
    if run.exists():
        shards = sorted(d for d in run.iterdir() if d.is_dir())
        status = ", ".join(
            f"[{d.name}]({d}/summary.md) {(d / 'STATUS').read_text().strip() if (d / 'STATUS').exists() else '?'}"
            for d in shards)
        lines.append(f"| {stamp} | {run.parent.name.replace('__', '/')} | {run.name} | {status} |")
pathlib.Path("INDEX.md").write_text("\n".join(lines) + "\n")
PY

  git add -A
  tree="$(git write-tree)"
  commit="$(git commit-tree "$tree" -m "ci-shots: $BRANCH $SHA run $RUN_NUMBER $SHARD ($MODE ${OUTCOME:-})")"
  if [ -n "$base" ]; then
    lease="--force-with-lease=refs/heads/ci-shots:$base"
  else
    lease="--force-with-lease=refs/heads/ci-shots:"
  fi
  if git push -q "$lease" origin "$commit:refs/heads/ci-shots"; then
    echo "published $SHARD_DIR ($MODE)"
    exit 0
  fi
  echo "push attempt $attempt failed, retrying"
  sleep $((attempt * 5))
done
echo "could not publish to ci-shots" >&2
exit 1
