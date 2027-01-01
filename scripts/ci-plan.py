#!/usr/bin/env python3
"""Picks the UI test shards for a run of .github/workflows/test.yml.

Prints `matrix=<json>` and `shards=<names>` for $GITHUB_OUTPUT.

A full run (every shard, about two hours) happens only on the test line's own branch
(FULL_RUN_BRANCH below), on a run started by hand with empty inputs, or when the head commit says
`CI-Full: yes`. `CI-Skip: yes` runs nothing, even there. Any other push (feature branches; dev
no longer triggers the workflow) runs nothing unless its head commit names what to run:
  - Actions → "Test widget variant" → Run workflow, inputs `shards` (e.g. "tour-5 tour-10") and/or
    `only` (e.g. "ChelateUITests/TourCTWizard ChelateUITests/ScreenshotTests/testCTWizardScreenshots");
  - or a line in the pushed head commit's message:
        CI-Shards: tour-5 tour-10
        CI-Only: ChelateUITests/TourCTWizard
`only` runs just the named tests, in one shard called "only".
"""
import json
import os
import re

# The test line's branch: pushes here run every shard unless the commit narrows it.
FULL_RUN_BRANCH = "claude/project-thread-4lecvb"

TOURS = {
    "tour-1": ["TourHomeSettings", "TourGuestSheets"],
    "tour-2": ["TourOverviewNodes"],
    "tour-3": ["TourGuestVM", "TourStorage"],
    "tour-4": ["TourVMWizard/test1Steps0to1", "TourVMWizard/test2Steps2to3"],
    "tour-5": ["TourCTWizard/test1Steps0to1", "TourCTWizard/test2Steps2to3"],
    "tour-6": ["TourLightPages"],
    "tour-7": ["TourLightWizards"],
    "tour-8": ["TourOtherGuests"],
    "tour-9": ["TourVMWizard/test3Steps4to5", "TourVMWizard/test4Steps6to7"],
    "tour-10": ["TourCTWizard/test3Steps4to5", "TourCTWizard/test4Steps6to7"],
    "tour-11": ["TourBackupJobs/test1ListDetail", "TourBackupJobs/test2New", "TourBackupJobs/test3Edit"],
    "tour-12": ["TourBackupJobs/test4SubPages"],
}
TOUR_CLASSES = sorted({t.split("/")[0] for tours in TOURS.values() for t in tours})
SHARDS = {"shots": " ".join(f"-skip-testing:ChelateUITests/{t}" for t in TOUR_CLASSES)}
SHARDS.update({name: " ".join(f"-only-testing:ChelateUITests/{t}" for t in tours) for name, tours in TOURS.items()})


def from_message(key):
    match = re.search(rf"^{key}:\s*(.+)$", os.environ.get("MSG", ""), re.MULTILINE | re.IGNORECASE)
    return match.group(1).strip() if match else ""


def wants_full():
    if os.environ.get("EVENT", "push") == "workflow_dispatch":
        return True
    if from_message("CI-Full").lower() in ("yes", "true", "1", "all"):
        return True
    return os.environ.get("BRANCH", "") == FULL_RUN_BRANCH


def main():
    shards = (os.environ.get("INPUT_SHARDS", "").strip() or from_message("CI-Shards")).replace(",", " ").split()
    only = (os.environ.get("INPUT_ONLY", "").strip() or from_message("CI-Only")).replace(",", " ").split()

    if only and from_message("CI-Skip").lower() not in ("yes", "true", "1"):
        tests = [t if t.startswith("ChelateUITests/") or t.startswith("ChelateTests/") else f"ChelateUITests/{t}"
                 for t in only]
        include = [{"shard": "only", "select": " ".join(f"-only-testing:{t}" for t in tests)}]
    else:
        unknown = [s for s in shards if s not in SHARDS]
        if unknown:
            raise SystemExit(f"unknown shards {unknown}; known: {list(SHARDS)}")
        if from_message("CI-Skip").lower() in ("yes", "true", "1"):
            names = []
        elif shards:
            names = shards
        else:
            names = list(SHARDS) if wants_full() else []
        include = [{"shard": name, "select": SHARDS[name]} for name in names]

    print("matrix=" + json.dumps({"include": include}))
    print("shards=" + " ".join(entry["shard"] for entry in include))


if __name__ == "__main__":
    main()
