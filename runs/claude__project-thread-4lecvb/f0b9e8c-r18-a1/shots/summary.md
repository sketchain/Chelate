# claude/project-thread-4lecvb @ f0b9e8c (shots): failed

https://github.com/sketchain/Chelate/actions/runs/47494089535

test step: `failure` · tests: 41 · failed: 1 · screenshots: 67 · logs: 2

## Failed

- **ChartSelectionScreenshots/testChartSelectionScreenshot()** (Failed, 2m 40s)
  - `ScreenshotTests.swift:73: Failed to get screenshot: Timed out while requesting screenshot.`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.0079s |
| App model | storePersistsServers() | Passed | 0.0024s |
| App model | addEditDelete() | Passed | 0.056s |
| App model | keychainRoundTrip() | Passed | 0.019s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.0071s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.26s |
| Presentation | mimeTypes() | Passed | 0.00038s |
| Presentation | bundledNoVNC() | Passed | 0.0041s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.002s |
| Presentation | taskProgressFromLog() | Passed | 0.0041s |
| Presentation | storageContentNames() | Passed | 0.0009s |
| Presentation | taskTypeNames() | Passed | 0.00085s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.0037s |
| Widgets and links | snapshotSummary() | Passed | 0.00035s |
| Widgets and links | widgetTexts() | Passed | 0.0049s |
| Widgets and links | accentGradient() | Passed | 0.00056s |
| Settings | defaultsAndPersistence() | Passed | 0.011s |
| Settings | dangerousActionConfirmation() | Passed | 0.0046s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.47s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.015s |
| Log | exportIsRedacted() | Passed | 0.0059s |
| Log | rotation() | Passed | 1m 3s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.025s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00038s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.0049s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Failed | 2m 40s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Passed | 1m 42s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Passed | 4m 21s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Passed | 4m 8s |
| HomeScreenshots | testHomeScreenshot() | Passed | 17s |
| HomeScreenshotsDark | testHomeScreenshot() | Passed | 20s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Passed | 1m 51s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Passed | 1m 45s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 58s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 55s |
| WalkthroughScreenshots | testScreenshots() | Passed | 2m 52s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 2m 35s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 2m 2s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 1m 13s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 2m 6s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m 12s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:73: error: -[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot] : Failed to get screenshot: Timed out while requesting screenshot.
Test Case '-[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot]' failed (160.074 seconds).
Failing tests:
** TEST FAILED **
```
