# claude/project-thread-il5nxd @ 3bbfbb3 (shots): failed

https://github.com/sketchain/Chelate/actions/runs/47632078000

test step: `failure` · tests: 51 · failed: 1 · screenshots: 195 · logs: 3

## Failed

- **ChartSelectionScreenshots/testChartSelectionScreenshot()** (Failed, 1m 39s)
  - `ScreenshotTests.swift:137: XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - node-pve is disabled`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.013s |
| App model | storePersistsServers() | Passed | 0.0039s |
| App model | addEditDelete() | Passed | 0.062s |
| App model | keychainRoundTrip() | Passed | 0.038s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.0076s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.055s |
| Presentation | mimeTypes() | Passed | 0.00053s |
| Presentation | bundledNoVNC() | Passed | 0.0066s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.00058s |
| Presentation | taskProgressFromLog() | Passed | 0.0035s |
| Presentation | storageContentNames() | Passed | 0.00053s |
| Presentation | taskTypeNames() | Passed | 0.00036s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.006s |
| Widgets and links | snapshotSummary() | Passed | 0.00093s |
| Widgets and links | widgetTexts() | Passed | 0.016s |
| Widgets and links | accentGradient() | Passed | 0.00036s |
| Settings | defaultsAndPersistence() | Passed | 0.0085s |
| Settings | dangerousActionConfirmation() | Passed | 0.0064s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.38s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.022s |
| Log | exportIsRedacted() | Passed | 0.01s |
| Log | rotation() | Passed | 54s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.0054s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00038s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.0015s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Failed | 1m 39s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 1m 6s |
| CloudInitStorageScreenshots | testCloudInit() | Passed | 1m 7s |
| CloudInitStorageScreenshots | testStorageUploadDelete() | Passed | 45s |
| CloudInitStorageScreenshotsDark | testCloudInit() | Passed | 9m 56s |
| CloudInitStorageScreenshotsDark | testStorageUploadDelete() | Passed | 4m 8s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 3m 18s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Passed | 3m 14s |
| HomeScreenshots | testHomeScreenshot() | Passed | 13s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 16s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 1m 33s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 34s |
| OptionsHardwareScreenshots | testCTOptionsAndResources() | Passed | 57s |
| OptionsHardwareScreenshots | testVMHardware() | Passed | 45s |
| OptionsHardwareScreenshots | testVMOptions() | Passed | 40s |
| OptionsHardwareScreenshotsDark | testCTOptionsAndResources() | Passed | 7m 28s |
| OptionsHardwareScreenshotsDark | testVMHardware() | Passed | 8m 25s |
| OptionsHardwareScreenshotsDark | testVMOptions() | Passed | 3m 38s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 55s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 1m |
| WalkthroughScreenshots | testScreenshots() | Passed | 2m 34s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 2m 19s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 42s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 1m 2s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 42s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m 3s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:137: error: -[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot] : XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - node-pve is disabled
Test Case '-[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot]' failed (99.274 seconds).
Failing tests:
** TEST FAILED **
```
