# dev @ c3c083a (shots): failed

https://github.com/sketchain/Chelate/actions/runs/53122809286

test step: `failure` · tests: 61 · failed: 1 · screenshots: 288 · logs: 18

## Failed

- **CloudInitStorageScreenshotsDark/testStorageUploadDelete()** (Failed, 5m 16s)
  - `ScreenshotTests.swift:115: XCTAssertTrue failed - missing upload-stop`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.01s |
| App model | storePersistsServers() | Passed | 0.0042s |
| App model | addEditDelete() | Passed | 0.048s |
| App model | keychainRoundTrip() | Passed | 0.051s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.014s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.00028s |
| Presentation | mimeTypes() | Passed | 0.00016s |
| Presentation | bundledNoVNC() | Passed | 0.0028s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.0027s |
| Presentation | taskProgressFromLog() | Passed | 0.12s |
| Presentation | storageContentNames() | Passed | 0.001s |
| Presentation | taskTypeNames() | Passed | 0.00055s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.004s |
| Widgets and links | snapshotSummary() | Passed | 0.0012s |
| Widgets and links | widgetTexts() | Passed | 0.0075s |
| Widgets and links | accentGradient() | Passed | 1s |
| Settings | defaultsAndPersistence() | Passed | 0.0057s |
| Settings | dangerousActionConfirmation() | Passed | 0.012s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.019s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.027s |
| Log | exportIsRedacted() | Passed | 0.006s |
| Log | rotation() | Passed | 53s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.0017s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00048s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.0015s |
| BackupJobsScreenshots | testCreateEditRun() | Passed | 15m |
| BackupJobsScreenshots | testListAndDetail() | Passed | 4m 44s |
| BackupJobsScreenshots | testReadOnly() | Passed | 1m 25s |
| BackupJobsScreenshotsDark | testCreateEditRun() | Passed | 10m |
| BackupJobsScreenshotsDark | testListAndDetail() | Passed | 4m 43s |
| BackupJobsScreenshotsDark | testReadOnly() | Passed | 1m 38s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Passed | 35s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 39s |
| CloudInitStorageScreenshots | testCloudInit() | Passed | 1m 8s |
| CloudInitStorageScreenshots | testStorageUploadDelete() | Passed | 54s |
| CloudInitStorageScreenshotsDark | testCloudInit() | Passed | 5m 23s |
| CloudInitStorageScreenshotsDark | testStorageUploadDelete() | Failed | 5m 16s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 3m 19s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Passed | 3m 20s |
| HomeScreenshots | testHomeScreenshot() | Passed | 13s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 17s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 1m 40s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 40s |
| OptionsHardwareScreenshots | testCTOptionsAndResources() | Passed | 51s |
| OptionsHardwareScreenshots | testVMHardware() | Passed | 43s |
| OptionsHardwareScreenshots | testVMOptions() | Passed | 42s |
| OptionsHardwareScreenshotsDark | testCTOptionsAndResources() | Passed | 7m 48s |
| OptionsHardwareScreenshotsDark | testVMHardware() | Passed | 8m 10s |
| OptionsHardwareScreenshotsDark | testVMOptions() | Passed | 3m 28s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 50s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 50s |
| SwipeDeleteCancelTests | testBackupJobRow() | Passed | 43s |
| SwipeDeleteCancelTests | testBackupRow() | Passed | 56s |
| SwipeDeleteCancelTests | testSnapshotRow() | Passed | 50s |
| SwipeDeleteCancelTests | testStorageRow() | Passed | 40s |
| WalkthroughScreenshots | testScreenshots() | Passed | 1m 53s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 1m 48s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 24s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 52s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 24s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:115: error: -[ChelateUITests.CloudInitStorageScreenshotsDark testStorageUploadDelete] : XCTAssertTrue failed - missing upload-stop
Test Case '-[ChelateUITests.CloudInitStorageScreenshotsDark testStorageUploadDelete]' failed (316.428 seconds).
Failing tests:
** TEST FAILED **
```
