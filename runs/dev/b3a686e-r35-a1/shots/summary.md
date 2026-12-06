# dev @ b3a686e (shots): failed

https://github.com/sketchain/Chelate/actions/runs/47620598236

test step: `failure` · tests: 47 · failed: 1 · screenshots: 151 · logs: 9

## Failed

- **GuestManagementScreenshotsDark/testGuestManagementScreenshots()** (Failed, 1m 50s)
  - `ScreenshotTests.swift:137: XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - backup-row is disabled`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.0062s |
| App model | storePersistsServers() | Passed | 0.0017s |
| App model | addEditDelete() | Passed | 0.029s |
| App model | keychainRoundTrip() | Passed | 0.015s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.0059s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.00021s |
| Presentation | mimeTypes() | Passed | 0.00012s |
| Presentation | bundledNoVNC() | Passed | 0.0029s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 2s |
| Presentation | taskProgressFromLog() | Passed | 0.0019s |
| Presentation | storageContentNames() | Passed | 0.00067s |
| Presentation | taskTypeNames() | Passed | 0.00043s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.0022s |
| Widgets and links | snapshotSummary() | Passed | 0.00091s |
| Widgets and links | widgetTexts() | Passed | 0.041s |
| Widgets and links | accentGradient() | Passed | 0.00023s |
| Settings | defaultsAndPersistence() | Passed | 0.0047s |
| Settings | dangerousActionConfirmation() | Passed | 0.0028s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.0056s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.015s |
| Log | exportIsRedacted() | Passed | 3s |
| Log | rotation() | Passed | 39s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.0034s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00025s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.0015s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Passed | 1m 22s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 38s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 3m 26s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Failed | 1m 50s |
| HomeScreenshots | testHomeScreenshot() | Passed | 55s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 29s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 3m 5s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 56s |
| OptionsHardwareScreenshots | testCTOptionsAndResources() | Passed | 45s |
| OptionsHardwareScreenshots | testVMHardware() | Passed | 38s |
| OptionsHardwareScreenshots | testVMOptions() | Passed | 37s |
| OptionsHardwareScreenshotsDark | testCTOptionsAndResources() | Passed | 7m 1s |
| OptionsHardwareScreenshotsDark | testVMHardware() | Passed | 8m 5s |
| OptionsHardwareScreenshotsDark | testVMOptions() | Passed | 3m 16s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 54s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 51s |
| WalkthroughScreenshots | testScreenshots() | Passed | 1m 48s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 1m 47s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 33s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 55s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 28s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:137: error: -[ChelateUITests.GuestManagementScreenshotsDark testGuestManagementScreenshots] : XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - backup-row is disabled
Test Case '-[ChelateUITests.GuestManagementScreenshotsDark testGuestManagementScreenshots]' failed (110.989 seconds).
Failing tests:
** TEST FAILED **
```
