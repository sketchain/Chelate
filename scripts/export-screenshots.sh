#!/usr/bin/env bash
# Exports the screenshot attachments (XCTAttachment, lifetime keepAlways) of the UI tests from an
# xcresult bundle as PNG files named "<attachment name>-<short sha>.png", and (if a log dir is
# given) the text attachments as "<attachment name>.txt".
#
# Usage: scripts/export-screenshots.sh <TestResults.xcresult> <output dir> <short sha> [log dir]
set -euo pipefail

RESULT="${1:?xcresult path}"
OUT="${2:?output dir}"
SHA="${3:?short sha}"
LOGS="${4:-}"

if [ ! -d "$RESULT" ]; then
  echo "no result bundle at $RESULT, nothing to export"
  exit 0
fi

RAW="$(mktemp -d)"
mkdir -p "$OUT"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$RAW"

python3 - "$RAW" "$OUT" "$SHA" "$LOGS" <<'PY'
import json, pathlib, re, shutil, sys

raw, out, sha = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
logs = pathlib.Path(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4] else None
if logs:
    logs.mkdir(parents=True, exist_ok=True)
manifest = json.loads((raw / "manifest.json").read_text())

def attachments(node):
    if isinstance(node, dict):
        if "exportedFileName" in node:
            yield node
        for value in node.values():
            yield from attachments(value)
    elif isinstance(node, list):
        for value in node:
            yield from attachments(value)

def clean(item, source):
    # suggestedHumanReadableName looks like "01-overview_0_<uuid>.png".
    name = item.get("suggestedHumanReadableName") or item.get("name") or source.stem
    name = pathlib.Path(name).stem
    name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}$", "", name)
    return re.sub(r"[^\w.-]+", "-", name).strip("-") or "attachment"

count = 0
for item in attachments(manifest):
    source = raw / item["exportedFileName"]
    if not source.exists():
        continue
    if logs and source.suffix.lower() in (".txt", ".text", ".log", ".json"):
        target = logs / f"{clean(item, source)}.txt"
        n = 2
        while target.exists():
            target = logs / f"{clean(item, source)}-{n}.txt"
            n += 1
        shutil.copyfile(source, target)
        continue
    if source.suffix.lower() != ".png":
        continue
    base = clean(item, source)
    target = out / f"{base}-{sha}.png"
    n = 2
    while target.exists():
        target = out / f"{base}-{n}-{sha}.png"
        n += 1
    shutil.copyfile(source, target)
    count += 1
    print(target.name)
print(f"exported {count} screenshot(s)")
PY
