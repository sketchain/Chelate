# claude/project-thread-4lecvb @ a08d587 (shots): failed

https://github.com/sketchain/Chelate/actions/runs/53110257599

test step: `failure` · tests: 61 · failed: 1 · screenshots: 294 · logs: 12

## Failed

- **CloudInitStorageScreenshotsDark/testCloudInit()** (Failed, 6m 57s)
  - `ScreenshotTests.swift:144: failed - guest-101 is disabled after 20 s (screen: Homelab)`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.0066s |
| App model | storePersistsServers() | Passed | 0.0051s |
| App model | addEditDelete() | Passed | 0.024s |
| App model | keychainRoundTrip() | Passed | 0.013s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.0072s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.00023s |
| Presentation | mimeTypes() | Passed | 0.00016s |
| Presentation | bundledNoVNC() | Passed | 0.0024s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.00052s |
| Presentation | taskProgressFromLog() | Passed | 0.003s |
| Presentation | storageContentNames() | Passed | 0.73s |
| Presentation | taskTypeNames() | Passed | 0.0011s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.0054s |
| Widgets and links | snapshotSummary() | Passed | 0.001s |
| Widgets and links | widgetTexts() | Passed | 0.0044s |
| Widgets and links | accentGradient() | Passed | 0.00048s |
| Settings | defaultsAndPersistence() | Passed | 0.91s |
| Settings | dangerousActionConfirmation() | Passed | 0.0042s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.0078s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.015s |
| Log | exportIsRedacted() | Passed | 0.0056s |
| Log | rotation() | Passed | 45s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.0015s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00052s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.00056s |
| BackupJobsScreenshots | testCreateEditRun() | Passed | 13m |
| BackupJobsScreenshots | testListAndDetail() | Passed | 4m 35s |
| BackupJobsScreenshots | testReadOnly() | Passed | 1m 35s |
| BackupJobsScreenshotsDark | testCreateEditRun() | Passed | 10m |
| BackupJobsScreenshotsDark | testListAndDetail() | Passed | 5m |
| BackupJobsScreenshotsDark | testReadOnly() | Passed | 1m 29s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Passed | 45s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 35s |
| CloudInitStorageScreenshots | testCloudInit() | Passed | 1m 13s |
| CloudInitStorageScreenshots | testStorageUploadDelete() | Passed | 44s |
| CloudInitStorageScreenshotsDark | testCloudInit() | Failed | 6m 57s |
| CloudInitStorageScreenshotsDark | testStorageUploadDelete() | Passed | 5m 9s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 2m 56s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Passed | 2m 54s |
| HomeScreenshots | testHomeScreenshot() | Passed | 14s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 16s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 1m 24s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 25s |
| OptionsHardwareScreenshots | testCTOptionsAndResources() | Passed | 41s |
| OptionsHardwareScreenshots | testVMHardware() | Passed | 35s |
| OptionsHardwareScreenshots | testVMOptions() | Passed | 35s |
| OptionsHardwareScreenshotsDark | testCTOptionsAndResources() | Passed | 6m 40s |
| OptionsHardwareScreenshotsDark | testVMHardware() | Passed | 8m 14s |
| OptionsHardwareScreenshotsDark | testVMOptions() | Passed | 3m 38s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 51s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 53s |
| SwipeDeleteCancelTests | testBackupJobRow() | Passed | 46s |
| SwipeDeleteCancelTests | testBackupRow() | Passed | 53s |
| SwipeDeleteCancelTests | testSnapshotRow() | Passed | 49s |
| SwipeDeleteCancelTests | testStorageRow() | Passed | 35s |
| WalkthroughScreenshots | testScreenshots() | Passed | 1m 46s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 2m |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 31s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 56s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 34s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 59s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:144: error: -[ChelateUITests.CloudInitStorageScreenshotsDark testCloudInit] : failed - guest-101 is disabled after 20 s (screen: Homelab)
Test Case '-[ChelateUITests.CloudInitStorageScreenshotsDark testCloudInit]' failed (417.583 seconds).
Failing tests:
** TEST FAILED **
```
