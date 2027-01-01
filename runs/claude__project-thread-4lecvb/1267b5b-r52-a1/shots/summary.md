# claude/project-thread-4lecvb @ 1267b5b (shots): failed

https://github.com/sketchain/Chelate/actions/runs/53091051469

test step: `failure` · tests: 61 · failed: 1 · screenshots: 287 · logs: 10

## Failed

- **CloudInitStorageScreenshotsDark/testCloudInit()** (Failed, 8m 7s)
  - `CloudInitStorageTests.swift:96: Failed to get matching snapshot: Timed out while evaluating UI query.`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.0072s |
| App model | storePersistsServers() | Passed | 0.0028s |
| App model | addEditDelete() | Passed | 0.059s |
| App model | keychainRoundTrip() | Passed | 0.025s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.012s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.00026s |
| Presentation | mimeTypes() | Passed | 0.00017s |
| Presentation | bundledNoVNC() | Passed | 0.0027s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.0018s |
| Presentation | taskProgressFromLog() | Passed | 0.039s |
| Presentation | storageContentNames() | Passed | 0.00071s |
| Presentation | taskTypeNames() | Passed | 0.00038s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.0056s |
| Widgets and links | snapshotSummary() | Passed | 0.0016s |
| Widgets and links | widgetTexts() | Passed | 0.016s |
| Widgets and links | accentGradient() | Passed | 0.00059s |
| Settings | defaultsAndPersistence() | Passed | 0.0083s |
| Settings | dangerousActionConfirmation() | Passed | 0.0043s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.011s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.023s |
| Log | exportIsRedacted() | Passed | 0.013s |
| Log | rotation() | Passed | 50s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.002s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00033s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.00058s |
| BackupJobsScreenshots | testCreateEditRun() | Passed | 13m |
| BackupJobsScreenshots | testListAndDetail() | Passed | 4m 40s |
| BackupJobsScreenshots | testReadOnly() | Passed | 1m 33s |
| BackupJobsScreenshotsDark | testCreateEditRun() | Passed | 8m 49s |
| BackupJobsScreenshotsDark | testListAndDetail() | Passed | 4m 12s |
| BackupJobsScreenshotsDark | testReadOnly() | Passed | 1m 22s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Passed | 33s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 37s |
| CloudInitStorageScreenshots | testCloudInit() | Passed | 1m 1s |
| CloudInitStorageScreenshots | testStorageUploadDelete() | Passed | 39s |
| CloudInitStorageScreenshotsDark | testCloudInit() | Failed | 8m 7s |
| CloudInitStorageScreenshotsDark | testStorageUploadDelete() | Passed | 4m 35s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 3m 22s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Passed | 3m 28s |
| HomeScreenshots | testHomeScreenshot() | Passed | 15s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 18s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 1m 31s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 35s |
| OptionsHardwareScreenshots | testCTOptionsAndResources() | Passed | 51s |
| OptionsHardwareScreenshots | testVMHardware() | Passed | 39s |
| OptionsHardwareScreenshots | testVMOptions() | Passed | 44s |
| OptionsHardwareScreenshotsDark | testCTOptionsAndResources() | Passed | 7m 20s |
| OptionsHardwareScreenshotsDark | testVMHardware() | Passed | 8m 6s |
| OptionsHardwareScreenshotsDark | testVMOptions() | Passed | 3m 31s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 45s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 48s |
| SwipeDeleteCancelTests | testBackupJobRow() | Passed | 44s |
| SwipeDeleteCancelTests | testBackupRow() | Passed | 56s |
| SwipeDeleteCancelTests | testSnapshotRow() | Passed | 51s |
| SwipeDeleteCancelTests | testStorageRow() | Passed | 40s |
| WalkthroughScreenshots | testScreenshots() | Passed | 2m 8s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 1m 55s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 35s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 57s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 34s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m 1s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/CloudInitStorageTests.swift:96: error: -[ChelateUITests.CloudInitStorageScreenshotsDark testCloudInit] : Failed to get matching snapshot: Timed out while evaluating UI query.
Test Case '-[ChelateUITests.CloudInitStorageScreenshotsDark testCloudInit]' failed (487.301 seconds).
Failing tests:
** TEST FAILED **
```
