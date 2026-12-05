# claude/project-thread-4lecvb @ 00a2380 (shots): failed

https://github.com/sketchain/Chelate/actions/runs/47482870213

test step: `failure` · tests: 41 · failed: 9 · screenshots: 37 · logs: 112

## Failed

- **ChartSelectionScreenshots/testChartSelectionScreenshot()** (Failed, 33s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **ChartSelectionScreenshotsDark/testChartSelectionScreenshot()** (Failed, 34s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **GuestManagementScreenshots/testGuestManagementScreenshots()** (Failed, 28s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **GuestManagementScreenshotsDark/testGuestManagementScreenshots()** (Failed, 31s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **HomeScreenshots/testHomeScreenshot()** (Failed, 39s)
  - `ScreenshotTests.swift:232: XCTAssertTrue failed`
- **HomeScreenshotsDark/testHomeScreenshot()** (Failed, 29s)
  - `ScreenshotTests.swift:232: XCTAssertTrue failed`
- **NodeAndDatacenterScreenshots/testNodeAndDatacenterScreenshots()** (Failed, 30s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **NodeAndDatacenterScreenshotsDark/testNodeAndDatacenterScreenshots()** (Failed, 33s)
  - `ScreenshotTests.swift:46: XCTAssertTrue failed - overview did not load`
- **WalkthroughScreenshots/testScreenshots()** (Failed, 2m 35s)
  - `ScreenshotTests.swift:104: XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - node-charts is disabled`

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| App model | serverConfigRoundTripAndTolerantDecoding() | Passed | 0.0095s |
| App model | storePersistsServers() | Passed | 0.0029s |
| App model | addEditDelete() | Passed | 0.042s |
| App model | keychainRoundTrip() | Passed | 0.017s |
| Presentation | errorMessagesAreHumanReadable() | Passed | 0.0098s |
| Presentation | buildInfoSummaryFormat() | Passed | 0.00024s |
| Presentation | mimeTypes() | Passed | 0.00017s |
| Presentation | bundledNoVNC() | Passed | 0.0038s |
| Presentation | byteFormattingUsesBinaryUnits() | Passed | 0.00099s |
| Presentation | taskProgressFromLog() | Passed | 0.0033s |
| Presentation | storageContentNames() | Passed | 10s |
| Presentation | taskTypeNames() | Passed | 0.0027s |
| Widgets and links | deepLinkRoundTrip() | Passed | 0.0062s |
| Widgets and links | snapshotSummary() | Passed | 0.00085s |
| Widgets and links | widgetTexts() | Passed | 0.019s |
| Widgets and links | accentGradient() | Passed | 0.00073s |
| Settings | defaultsAndPersistence() | Passed | 0.37s |
| Settings | dangerousActionConfirmation() | Passed | 0.0044s |
| Settings | launchSelectionAndDeepLinks() | Passed | 0.009s |
| Settings | forgetCertificateAndAddWithoutSelecting() | Passed | 0.018s |
| Log | exportIsRedacted() | Passed | 0.0059s |
| Log | rotation() | Passed | 51s |
| Chart selection popover | flipsToTheFarSideOfTheRule() | Passed | 0.0015s |
| Chart selection popover | movesDownWhenThePointIsHigh() | Passed | 0.00056s |
| Chart selection popover | staysInsideThePlot() | Passed | 0.0011s |
| ChartSelectionScreenshots | testChartSelectionScreenshot() | Failed | 33s |
| ChartSelectionScreenshotsDark | testChartSelectionScreenshot() | Failed | 34s |
| GuestManagementScreenshots | testGuestManagementScreenshots() | Failed | 28s |
| GuestManagementScreenshotsDark | testGuestManagementScreenshots() | Failed | 31s |
| HomeScreenshots | testHomeScreenshot() | Failed | 39s |
| HomeScreenshotsDark | testHomeScreenshot() | Failed | 29s |
| NodeAndDatacenterScreenshots | testNodeAndDatacenterScreenshots() | Failed | 30s |
| NodeAndDatacenterScreenshotsDark | testNodeAndDatacenterScreenshots() | Failed | 33s |
| SettingsScreenshots | testSettingsScreenshots() | Passed | 1m 9s |
| SettingsScreenshotsDark | testSettingsScreenshots() | Passed | 1m 2s |
| WalkthroughScreenshots | testScreenshots() | Failed | 2m 35s |
| WalkthroughScreenshotsDark | testScreenshots() | Passed | 2m 26s |
| WizardScreenshots | testCTWizardScreenshots() | Passed | 1m 56s |
| WizardScreenshots | testVMWizardScreenshots() | Passed | 1m 5s |
| WizardScreenshotsDark | testCTWizardScreenshots() | Passed | 1m 51s |
| WizardScreenshotsDark | testVMWizardScreenshots() | Passed | 1m 7s |

## Log excerpts

```
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.ChartSelectionScreenshots testChartSelectionScreenshot]' failed (33.362 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.ChartSelectionScreenshotsDark testChartSelectionScreenshot] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.ChartSelectionScreenshotsDark testChartSelectionScreenshot]' failed (34.743 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.GuestManagementScreenshots testGuestManagementScreenshots] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.GuestManagementScreenshots testGuestManagementScreenshots]' failed (28.725 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.GuestManagementScreenshotsDark testGuestManagementScreenshots] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.GuestManagementScreenshotsDark testGuestManagementScreenshots]' failed (31.419 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:232: error: -[ChelateUITests.HomeScreenshots testHomeScreenshot] : XCTAssertTrue failed
Test Case '-[ChelateUITests.HomeScreenshots testHomeScreenshot]' failed (39.730 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:232: error: -[ChelateUITests.HomeScreenshotsDark testHomeScreenshot] : XCTAssertTrue failed
Test Case '-[ChelateUITests.HomeScreenshotsDark testHomeScreenshot]' failed (29.546 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.NodeAndDatacenterScreenshots testNodeAndDatacenterScreenshots] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.NodeAndDatacenterScreenshots testNodeAndDatacenterScreenshots]' failed (30.609 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:46: error: -[ChelateUITests.NodeAndDatacenterScreenshotsDark testNodeAndDatacenterScreenshots] : XCTAssertTrue failed - overview did not load
Test Case '-[ChelateUITests.NodeAndDatacenterScreenshotsDark testNodeAndDatacenterScreenshots]' failed (33.170 seconds).
/Users/runner/work/Chelate/Chelate/App/UITests/ScreenshotTests.swift:104: error: -[ChelateUITests.WalkthroughScreenshots testScreenshots] : XCTAssertEqual failed: ("XCTWaiterResult(rawValue: 2)") is not equal to ("XCTWaiterResult(rawValue: 1)") - node-charts is disabled
Test Case '-[ChelateUITests.WalkthroughScreenshots testScreenshots]' failed (155.939 seconds).
Failing tests:
** TEST FAILED **
```
