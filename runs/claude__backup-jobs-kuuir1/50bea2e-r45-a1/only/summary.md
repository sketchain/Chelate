# claude/backup-jobs-kuuir1 @ 50bea2e (only): failed

https://github.com/sketchain/Chelate/actions/runs/53035820370

test step: `failure` · tests: 6 · failed: 2 · screenshots: 88 · logs: 49

## Failed

- **BackupJobsScreenshots/testCreateEditRun()** (Failed, 14m)
  - `BackupJobsTests.swift:316: XCTAssertTrue failed - cancel deleted the job`
- **BackupJobsScreenshotsDark/testCreateEditRun()** (Failed, 10m)
  - `BackupJobsTests.swift:316: XCTAssertTrue failed - cancel deleted the job`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| BackupJobsScreenshots | testCreateEditRun() | Failed | 14m |
| BackupJobsScreenshots | testListAndDetail() | Passed | 5m 12s |
| BackupJobsScreenshots | testReadOnly() | Passed | 1m 33s |
| BackupJobsScreenshotsDark | testCreateEditRun() | Failed | 10m |
| BackupJobsScreenshotsDark | testListAndDetail() | Passed | 5m 9s |
| BackupJobsScreenshotsDark | testReadOnly() | Passed | 1m 43s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/BackupJobsTests.swift:316: error: -[ChelateUITests.BackupJobsScreenshots testCreateEditRun] : XCTAssertTrue failed - cancel deleted the job
Test Case '-[ChelateUITests.BackupJobsScreenshots testCreateEditRun]' failed (868.482 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/BackupJobsTests.swift:316: error: -[ChelateUITests.BackupJobsScreenshotsDark testCreateEditRun] : XCTAssertTrue failed - cancel deleted the job
Test Case '-[ChelateUITests.BackupJobsScreenshotsDark testCreateEditRun]' failed (659.618 seconds).
Failing tests:
** TEST FAILED **
```
