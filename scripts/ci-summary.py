#!/usr/bin/env python3
"""Writes summary.md / summary.json / STATUS for a UI test run (see publish-ci-shots.sh)."""
import argparse
import json
import pathlib
import re
import subprocess


def xcresult_tests(path):
    """Test cases from `xcresulttool get test-results tests`, or (None, error)."""
    if not pathlib.Path(path).exists():
        return None, "no result bundle (the build or the test run did not start)"
    try:
        raw = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", path, "--format", "json"],
            check=True, capture_output=True, text=True, timeout=300,
        ).stdout
    except Exception as error:  # noqa: BLE001
        return None, f"xcresulttool failed: {error}"
    data = json.loads(raw)
    cases = []

    def failures(node):
        out = []
        for child in node.get("children", []) or []:
            if "Failure" in child.get("nodeType", ""):
                out.append(child.get("name", ""))
            out.extend(failures(child))
        return out

    def walk(node, trail):
        kind = node.get("nodeType", "")
        if kind == "Test Case":
            cases.append({
                "suite": "/".join(trail[-1:]),
                "name": node.get("name", ""),
                "result": node.get("result", "?"),
                "duration": node.get("duration", ""),
                "failures": failures(node)[:20],
            })
            return
        for child in node.get("children", []) or []:
            walk(child, trail + ([node.get("name", "")] if kind == "Test Suite" else []))

    for node in data.get("testNodes", []):
        walk(node, [])
    return cases, None


def log_excerpts(log_path):
    path = pathlib.Path(log_path)
    if not path.exists():
        return []
    keep = []
    pattern = re.compile(r"(error:|\*\* (TEST|BUILD|ARCHIVE) (FAILED|SUCCEEDED) \*\*|Testing failed:|Test Case .* failed|"
                         r"Restarting after unexpected exit|crashed|server died|Failing tests:)")
    for line in path.read_text(errors="replace").splitlines():
        if pattern.search(line):
            line = line.strip()
            if line not in keep:
                keep.append(line[:400])
    return keep[:120]


def main():
    parser = argparse.ArgumentParser()
    for name in ("result", "log", "outcome", "branch", "sha", "shard", "url", "shots", "logs", "out"):
        parser.add_argument(f"--{name}", default="")
    args = parser.parse_args()
    out = pathlib.Path(args.out)

    cases, error = xcresult_tests(args.result)
    shots = sorted(p.name for p in pathlib.Path(args.shots).glob("*") if p.is_file()) if args.shots else []
    logs = sorted(p.name for p in pathlib.Path(args.logs).glob("*") if p.is_file()) if args.logs else []
    excerpts = log_excerpts(args.log)

    failed = [c for c in (cases or []) if c["result"] not in ("Passed", "Skipped", "Expected Failure")]
    if cases is None:
        status = "error"
    elif failed or args.outcome not in ("success", ""):
        status = "failed"
    else:
        status = "passed"

    summary = {
        "branch": args.branch, "sha": args.sha, "shard": args.shard, "url": args.url, "status": status,
        "step_outcome": args.outcome, "error": error,
        "tests": cases or [], "screenshots": shots, "logs": logs, "log_excerpts": excerpts,
    }
    (out / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=1))
    (out / "STATUS").write_text(status + "\n")

    md = [f"# {args.branch} @ {args.sha} ({args.shard}): {status}", "", args.url, "",
          f"test step: `{args.outcome}` · tests: {len(cases or [])} · failed: {len(failed)} · "
          f"screenshots: {len(shots)} · logs: {len(logs)}", ""]
    if error:
        md += [f"**{error}**", ""]
    if failed:
        md += ["## Failed", ""]
        for case in failed:
            md.append(f"- **{case['suite']}/{case['name']}** ({case['result']}, {case['duration']})")
            for message in case["failures"]:
                md.append(f"  - `{message[:500]}`")
        md.append("")
    expected = [c for c in (cases or []) if c["result"] == "Expected Failure"]
    if expected:
        md += ["## Reported problems (tour, not gating)", ""]
        for case in expected:
            md.append(f"- **{case['suite']}/{case['name']}** ({case['duration']})")
            for message in case["failures"]:
                md.append(f"  - `{message[:1500]}`")
        md.append("")
    if cases:
        md += ["## All tests", "", "| suite | test | result | time |", "| --- | --- | --- | --- |"]
        md += [f"| {c['suite']} | {c['name']} | {c['result']} | {c['duration']} |" for c in cases]
        md.append("")
    if excerpts:
        md += ["## Log excerpts", "", "```"] + excerpts + ["```", ""]
    (out / "summary.md").write_text("\n".join(md))
    print(f"status {status}: {len(cases or [])} tests, {len(failed)} failed, {len(shots)} screenshots")


if __name__ == "__main__":
    main()
