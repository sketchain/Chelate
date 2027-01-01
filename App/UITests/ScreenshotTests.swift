import XCTest

/// Walks through the app in demo mode (`-ChelateDemo`, fixture server, no network) and attaches
/// a screenshot of every main screen. CI exports the attachments from the xcresult bundle.
///
/// The screens are split into small test classes, each with a light and a dark subclass, so CI
/// can spread them over parallel simulator clones (`-parallel-testing-enabled`).
class ScreenshotTestCase: XCTestCase {
    func cancelSheet() {
        let cancel = app.buttons["取消"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        // Wait for the sheet to go away: rows under a sheet read as disabled.
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: cancel)
        _ = XCTWaiter.wait(for: [gone], timeout: 10)
        settle(1)
    }

    var app: XCUIApplication!

    /// Overridden by the dark subclasses.
    var appearance: XCUIDevice.Appearance { .light }

    /// Light / dark suffix appended to every screenshot name.
    var appearanceSuffix: String { appearance == .dark ? "dark" : "light" }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    /// Runs `body` in this class's appearance (system appearance, so sheets and dialogs follow
    /// too); screenshot names get a "-light" / "-dark" suffix.
    func inAppearance(_ body: () -> Void) {
        XCUIDevice.shared.appearance = appearance
        body()
        app.terminate()
    }

    func launch(_ extra: [String] = [], openOverview: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-ChelateDemo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                              "-ChelateDemoTheme", appearance == .dark ? "dark" : "light"] + extra
        app.launch()
        dismissSystemBanners()
        if openOverview { openOverviewIfNeeded() }
    }

    /// On iPhone the app starts on the home screen (server list).
    func openOverviewIfNeeded() {
        let node = element("node-pve")
        let overview = app.buttons["总览"].firstMatch
        for _ in 0..<3 where !node.exists {
            dismissSystemBanners()
            if overview.waitForExistence(timeout: 10), !node.exists { overview.tap() }
            if node.waitForExistence(timeout: 8) { break }
        }
        XCTAssertTrue(node.waitForExistence(timeout: 5), "overview did not load")
    }

    /// Hosted simulators can show a system banner after boot ("Ready for Apple Intelligence");
    /// while it is up, taps in the app get lost. Swipes such banners away.
    func dismissSystemBanners() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let banner = springboard.descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
            guard banner.exists, let frame = try? banner.snapshot().frame, frame.height > 1 else { return }
            let origin = springboard.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: frame.midX, dy: max(frame.minY - 60, 2))))
            _ = banner.waitForNonExistence(timeout: 3)
        }
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(name)-\(appearanceSuffix)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Lets loading finish and animations settle before a screenshot.
    func settle(_ seconds: TimeInterval = 1.5) {
        let expectation = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { expectation.fulfill() }
        wait(for: [expectation], timeout: seconds + 5)
    }

    /// A short drag on the content (up: content moves up, like swipeUp but about a quarter screen).
    func dragContent(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: up ? 0.62 : 0.38))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: up ? 0.38 : 0.62))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        settle(0.5)
    }

    func tap(_ identifier: String, scrolling: Bool = true) {
        let target = element(identifier)
        // Rows of long lists only exist once scrolled into view.
        if scrolling && !target.waitForExistence(timeout: 5) {
            var attempts = 0
            while !target.exists && attempts < 6 {
                app.swipeUp()
                attempts += 1
            }
        }
        XCTAssertTrue(target.waitForExistence(timeout: 15), "missing \(identifier)")
        if scrolling {
            // isHittable can be true for a row whose centre is below the screen: go by the frame.
            let screen = app.windows.firstMatch.frame
            var attempts = 0
            while (!target.isHittable || target.frame.maxY > screen.maxY - 40) && attempts < 6 {
                app.swipeUp()
                attempts += 1
            }
        }
        // A row can count as hittable while its centre sits under the bottom toolbar or tab bar,
        // and the tap then lands on the bar. Nudge it above the bars.
        if scrolling {
            var nudges = 0
            while nudges < 3, let frame = try? target.snapshot().frame, frame.midY > app.frame.maxY - 100 {
                dragContent(up: true)
                guard let moved = try? target.snapshot().frame, abs(moved.midY - frame.midY) >= 1 else { break }
                nudges += 1
            }
        }
        dismissSystemBanners()
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: target)
        if XCTWaiter.wait(for: [enabled], timeout: 20) != .completed {
            let gone = !target.exists
            if !gone && target.isHittable {
                // The predicate can keep reading false while the hosted simulator's accessibility
                // queries time out, with the element on screen and usable (seen on a plain overview
                // row, picture attached): note it and tap.
                snapshot("slow-enabled-\(identifier)")
                XCTContext.runActivity(named: "\(identifier): enabled check timed out, element is usable") { _ in }
            } else {
                // Say whether the element is really disabled or gone because the screen changed
                // under the test (a page popped, a sheet covered it), and keep a picture of it.
                let bar = app.navigationBars.firstMatch
                let screenTitle = bar.exists ? bar.identifier : "no navigation bar"
                snapshot("not-enabled-\(identifier)")
                XCTFail("\(identifier) is \(gone ? "gone" : "disabled") after 20 s (screen: \(screenTitle))")
            }
        }
        waitUntilStill(target)
        target.tap()
    }

    /// Waits until the element stops moving (lists shift while rows load or the home title is
    /// measured, and a tap at a stale position lands on the row next to it).
    func waitUntilStill(_ target: XCUIElement, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = try? target.snapshot().frame
        while Date() < deadline {
            settle(0.3)
            let now = try? target.snapshot().frame
            if let now, now == last { return }
            last = now
        }
    }

    /// Taps a control and waits for what it opens; taps again (up to three times) if a tap got
    /// lost, e.g. on a row that moved while the page was still loading.
    func tap(_ identifier: String, opening expected: @autoclosure () -> XCUIElement, _ message: String) {
        for attempt in 0..<3 {
            if attempt == 0 || element(identifier).exists { tap(identifier) }
            if expected().waitForExistence(timeout: 8) { return }
        }
        XCTFail(message)
    }

    func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }
}

class WalkthroughScreenshots: ScreenshotTestCase {
    func testScreenshots() {
        inAppearance(walkthrough)
    }

    func walkthrough() {
        launch()
        settle()
        snapshot("01-overview")

        tap("node-pve")
        XCTAssertTrue(app.staticTexts["PVE"].waitForExistence(timeout: 10))
        settle()
        snapshot("02-node-detail")

        tap("node-charts")
        XCTAssertTrue(element("chart-cpu").waitForExistence(timeout: 10))
        settle(2)
        snapshot("03-node-monitor")
        // Exercise the long-press + drag selection gesture once.
        let chart = element("chart-memory")
        if chart.waitForExistence(timeout: 5) {
            let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            let end = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
            start.press(forDuration: 0.6, thenDragTo: end)
        }
        goBack()

        tap("node-tasks")
        XCTAssertTrue(element("task-row").waitForExistence(timeout: 10))
        settle()
        snapshot("09-tasks")
        goBack()
        goBack()

        tap("guest-100")
        XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10))
        settle()
        snapshot("05-guest-detail")
        goBack()

        tap("storage-local")
        XCTAssertTrue(element("storage-download-url").waitForExistence(timeout: 10))
        settle()
        snapshot("06-storage-detail")

        tap("storage-download-url", scrolling: false)
        XCTAssertTrue(element("download-filename-field").waitForExistence(timeout: 10))
        settle(2.5) // metadata lookup is debounced
        snapshot("07-download-url")
        app.buttons["取消"].firstMatch.tap()
        settle(1)

        tap("storage-templates", scrolling: false)
        XCTAssertTrue(app.staticTexts["Debian 13 (standard)"].waitForExistence(timeout: 10))
        settle()
        snapshot("08-templates")

        // Tap a row in the middle: the confirmation dialog is anchored on that row.
        let rows = app.descendants(matching: .any).matching(identifier: "template-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let hittable = rows.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertFalse(hittable.isEmpty, "no visible template rows")
        hittable[hittable.count / 2].tap()
        XCTAssertTrue(app.buttons["复制下载链接"].waitForExistence(timeout: 10), "template dialog did not open")
        settle()
        snapshot("08-templates-dialog")
    }
}

final class WalkthroughScreenshotsDark: WalkthroughScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class HomeScreenshots: ScreenshotTestCase {
    /// Home (server list) after the title's highlight sweep has finished. iPhone launches on it.
    /// Also checks the title position: its top should be about 20 pt below the top of the safe
    /// area (the top of the navigation bar on the next screen).
    func testHomeScreenshot() {
        inAppearance {
            launch(openOverview: false)
            let title = element("home-title")
            XCTAssertTrue(title.waitForExistence(timeout: 10), "app did not launch on the home screen")
            XCTAssertFalse(element("node-pve").exists, "app should not open the overview on launch")
            settle(2.5) // the sweep runs once for about 1 s
            snapshot("00-home")

            // The identifier can also surface on the containing list cell; use the tightest
            // match, which is the title text itself.
            let matches = app.descendants(matching: .any).matching(identifier: "home-title").allElementsBoundByIndex
            let titleTop = (matches.min { $0.frame.height < $1.frame.height } ?? title).frame.minY
            dismissSystemBanners()
            app.buttons["总览"].firstMatch.tap()
            let bar = app.navigationBars.firstMatch
            if !bar.waitForExistence(timeout: 6) {
                dismissSystemBanners()
                if app.buttons["总览"].firstMatch.exists { app.buttons["总览"].firstMatch.tap() }
            }
            XCTAssertTrue(bar.waitForExistence(timeout: 10))
            let gap = titleTop - bar.frame.minY
            let note = XCTAttachment(string: "home title top \(titleTop), safe area top \(bar.frame.minY), gap \(gap)")
            note.name = "home-title-gap-\(appearanceSuffix)"
            note.lifetime = .keepAlways
            add(note)
            XCTAssertGreaterThanOrEqual(gap, 14, "home title too high (\(gap) pt)")
            XCTAssertLessThanOrEqual(gap, 26, "home title too low (\(gap) pt)")
        }
    }
}

final class HomeScreenshotsDark: HomeScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class SettingsScreenshots: ScreenshotTestCase {
    /// Settings, a server's settings and (demo only) the widget gallery.
    func testSettingsScreenshots() {
        inAppearance {
            launch(openOverview: false)
            tap("home-settings")
            XCTAssertTrue(element("settings-auto-refresh").waitForExistence(timeout: 10), "settings did not open")
            settle()
            snapshot("10-settings")

            tap("settings-server-Homelab")
            // A tap right after the list appears is now and then lost on the hosted simulator:
            // tap once more if the row is still there.
            if !element("server-fingerprint").waitForExistence(timeout: 5), element("settings-server-Homelab").exists {
                tap("settings-server-Homelab")
            }
            XCTAssertTrue(element("server-fingerprint").waitForExistence(timeout: 10), "server settings did not open")
            settle()
            snapshot("11-server-settings")
            goBack()

            tap("settings-widget-gallery")
            XCTAssertTrue(element("widget-gallery").waitForExistence(timeout: 10), "widget gallery did not open")
            settle()
            snapshot("12-widget-gallery")
        }
    }
}

final class SettingsScreenshotsDark: SettingsScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class ChartSelectionScreenshots: ScreenshotTestCase {
    /// Long-press popover on the node CPU chart (selection pinned by the demo launch argument,
    /// since a screenshot cannot be taken while XCUITest holds a gesture).
    func testChartSelectionScreenshot() {
        inAppearance {
            launch(["-ChelateDemoChartSelection"])
            tap("node-pve")
            tap("node-charts")
            XCTAssertTrue(element("chart-cpu").waitForExistence(timeout: 10))
            settle(2)
            snapshot("04-node-monitor-selection")
        }
    }
}

final class ChartSelectionScreenshotsDark: ChartSelectionScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class WizardScreenshots: ScreenshotTestCase {
    func nextStep() {
        let next = app.buttons["wizard-next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: next)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, "next step is disabled")
        next.tap()
        settle(1)
    }

    /// Create VM wizard: general, OS, system, disks and the confirm page.
    func testVMWizardScreenshots() {
        inAppearance {
            launch()
            tap("overview-menu", scrolling: false)
            app.buttons["新建虚拟机"].firstMatch.tap()
            XCTAssertTrue(element("wizard-step-0").waitForExistence(timeout: 10), "VM wizard did not open")
            settle(2)
            snapshot("13-vm-wizard-general")
            nextStep()
            let noMedia = app.buttons["不使用任何介质"].firstMatch
            if noMedia.waitForExistence(timeout: 5) { noMedia.tap() }
            settle()
            snapshot("13-vm-wizard-os")
            nextStep()
            snapshot("13-vm-wizard-system")
            nextStep()
            snapshot("13-vm-wizard-disks")
            nextStep() // CPU
            nextStep() // memory
            nextStep() // network
            nextStep() // confirm
            XCTAssertTrue(app.buttons["wizard-create"].waitForExistence(timeout: 10), "confirm page missing")
            snapshot("13-vm-wizard-confirm")
        }
    }

    /// Create CT wizard: general, template, disks and the confirm page.
    func testCTWizardScreenshots() {
        inAppearance {
            launch()
            tap("overview-menu", scrolling: false)
            app.buttons["新建容器"].firstMatch.tap()
            XCTAssertTrue(element("wizard-step-0").waitForExistence(timeout: 10), "CT wizard did not open")
            settle(2)
            // Confirm first: with the keyboard up the list can unload the row under it, while the
            // password row above the focused one stays in view.
            let confirm = element("ct-password-confirm")
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "missing ct-password-confirm")
            waitUntilStill(confirm)
            confirm.tap()
            confirm.typeText("demo-password")
            let password = element("ct-password")
            XCTAssertTrue(password.waitForExistence(timeout: 5), "missing ct-password")
            waitUntilStill(password)
            password.tap()
            password.typeText("demo-password")
            snapshot("14-ct-wizard-general")
            nextStep()
            let template = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'debian-13-standard'")).firstMatch
            XCTAssertTrue(element("ct-template").waitForExistence(timeout: 10), "missing ct-template")
            // The menu item's tap can get lost while the menu still animates in (next stays
            // disabled with no template picked): pick it again until next is enabled.
            let next = app.buttons["wizard-next"].firstMatch
            for _ in 0..<3 {
                tap("ct-template", opening: template, "template menu did not open")
                waitUntilStill(template)
                template.tap()
                settle()
                if next.waitForExistence(timeout: 5), next.isEnabled { break }
            }
            snapshot("14-ct-wizard-template")
            nextStep()
            snapshot("14-ct-wizard-disks")
            nextStep() // CPU
            nextStep() // memory
            nextStep() // network
            nextStep() // DNS
            nextStep() // confirm
            XCTAssertTrue(app.buttons["wizard-create"].waitForExistence(timeout: 10), "confirm page missing")
            snapshot("14-ct-wizard-confirm")
        }
    }
}

final class WizardScreenshotsDark: WizardScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class GuestManagementScreenshots: ScreenshotTestCase {

    /// Backups, backup now, restore, clone, migrate, remove and the hardware page.
    func testGuestManagementScreenshots() {
        inAppearance {
            launch()
            tap("guest-100")
            XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10))
            tap("backup-row", opening: element("restore-start"), "restore form did not open")
            settle(2)
            snapshot("17-restore")
            cancelSheet()
            snapshot("15-backups")

            tap("backup-now")
            XCTAssertTrue(element("backup-start").waitForExistence(timeout: 10), "backup form did not open")
            settle(2)
            snapshot("16-backup-now")
            cancelSheet()

            tap("guest-clone")
            XCTAssertTrue(element("clone-start").waitForExistence(timeout: 10), "clone form did not open")
            settle(2)
            snapshot("18-clone")
            cancelSheet()

            tap("guest-migrate")
            XCTAssertTrue(element("migrate-start").waitForExistence(timeout: 10), "migrate form did not open")
            settle(2)
            snapshot("19-migrate")
            cancelSheet()

            app.swipeDown()
            app.swipeDown()
            tap("guest-hardware")
            XCTAssertTrue(element("hardware-processor").waitForExistence(timeout: 10), "hardware page did not open")
            settle()
            snapshot("21-hardware")
            goBack()
            goBack()

            tap("guest-201")
            XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10))
            tap("guest-destroy")
            XCTAssertTrue(element("destroy-confirmation").waitForExistence(timeout: 10), "remove form did not open")
            settle()
            snapshot("20-destroy")
        }
    }
}

final class GuestManagementScreenshotsDark: GuestManagementScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

class NodeAndDatacenterScreenshots: ScreenshotTestCase {
    /// System log, updates, the datacenter page and its firewall.
    func testNodeAndDatacenterScreenshots() {
        inAppearance {
            launch()
            tap("node-pve")
            tap("node-syslog")
            XCTAssertTrue(element("syslog-list").waitForExistence(timeout: 10), "system log did not open")
            settle(2)
            snapshot("22-syslog")
            goBack()

            tap("node-updates")
            XCTAssertTrue(element("apt-package").waitForExistence(timeout: 10), "updates did not open")
            settle()
            snapshot("23-updates")
            app.terminate()

            launch(openOverview: false)
            XCTAssertTrue(element("home-title").waitForExistence(timeout: 15), "home did not load")
            // The firewall row is the last one and can sit below the fold, so wait for the page title.
            tap("home-datacenter", opening: app.navigationBars["数据中心"], "datacenter did not open")
            settle(2)
            snapshot("24-datacenter")
            tap("datacenter-firewall")
            XCTAssertTrue(element("firewall-enable").waitForExistence(timeout: 10), "firewall did not open")
            settle()
            snapshot("25-firewall")
        }
    }
}

final class NodeAndDatacenterScreenshotsDark: NodeAndDatacenterScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}

/// 「选项」 and 「硬件」/「资源」 of a VM and a container: every row, editor and device action, with
/// a screenshot before and after (cancel and confirm). The dark run takes every step; the light
/// run only the pages.
class OptionsHardwareScreenshots: ScreenshotTestCase {
    private var full: Bool { appearance == .dark }
    private var counter = 0

    /// Page screenshot (both appearances).
    private func page(_ name: String) {
        counter += 1
        settle()
        snapshot(String(format: "6%02d-%@", counter, name))
    }

    /// Step screenshot (dark only).
    private func step(_ name: String) {
        guard full else { return }
        counter += 1
        settle(1)
        snapshot(String(format: "6%02d-%@", counter, name))
    }

    private func menuItem(_ label: String) {
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "missing menu item \(label)")
        item.tap()
    }

    /// Taps the switch of a toggle row (its right edge).
    private func flip(_ identifier: String) {
        let target = element(identifier)
        // Rows scrolled out of a lazy list don't exist: look above, then below.
        var attempts = 0
        while !target.waitForExistence(timeout: 2) && attempts < 12 {
            if attempts < 6 { app.swipeDown() } else { app.swipeUp() }
            attempts += 1
        }
        XCTAssertTrue(target.waitForExistence(timeout: 10), "missing \(identifier)")
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// Opens an editor, screenshots it, then cancels.
    private func peek(_ identifier: String, _ name: String) {
        tap(identifier)
        XCTAssertTrue(app.buttons["取消"].firstMatch.waitForExistence(timeout: 10), "\(identifier) did not open")
        step(name)
        cancelSheet()
    }

    private func save() {
        tap("edit-save", scrolling: false)
        settle(1.5)
    }

    /// Waits for the task sheet of a started task and closes it.
    private func finishTask(_ name: String) {
        let done = app.buttons["完成"].firstMatch
        let background = app.buttons["后台运行"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 12) || background.exists, "task sheet did not open")
        step(name)
        if done.exists { done.tap() } else { background.tap() }
        settle(1.5)
    }

    private func openGuest(_ vmid: Int) {
        tap("guest-\(vmid)")
        XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10))
    }

    private func device(_ key: String, _ action: String) {
        rowMenu("device-\(key)", action)
    }

    /// Opens a row's menu and picks `action`.
    private func rowMenu(_ identifier: String, _ action: String) {
        tap(identifier)
        // A tap while the list still scrolls doesn't open the menu.
        if !app.buttons[action].firstMatch.waitForExistence(timeout: 4) {
            settle(1)
            element(identifier).tap()
        }
        menuItem(action)
    }

    // The dark walkthrough of options + hardware ran past the 10-minute allowance as one test.
    func testVMOptions() {
        executionTimeAllowance = 1200
        inAppearance {
            launch()
            openGuest(100)
            tap("guest-options")
            XCTAssertTrue(element("option-name").waitForExistence(timeout: 10), "options did not open")
            page("vm-options")
            if full {
                peek("option-name", "vm-option-name")
                peek("option-startup", "vm-option-startup")
                peek("option-ostype", "vm-option-ostype")
                peek("option-boot", "vm-option-boot")
                peek("option-hotplug", "vm-option-hotplug")
                peek("option-localtime", "vm-option-localtime")
                peek("option-startdate", "vm-option-startdate")
                tap("option-agent")
                step("vm-option-agent")
                flip("agent-enabled")
                step("vm-option-agent-off")
                save()
                step("vm-options-after-agent")
                peek("option-vmstate", "vm-option-vmstate")
                flip("option-toggle-protection")
                step("vm-options-after-protection")
                app.swipeUp()
                step("vm-options-bottom")
            }
        }
    }

    func testVMHardware() {
        executionTimeAllowance = 1200
        inAppearance {
            launch()
            openGuest(100)
            tap("guest-hardware")
            XCTAssertTrue(element("hardware-processor").waitForExistence(timeout: 10), "hardware did not open")
            page("vm-hardware")
            if full {
                peek("hardware-processor", "vm-hw-processor")
                peek("hardware-memory", "vm-hw-memory")
                peek("hardware-bios", "vm-hw-bios")
                peek("hardware-display", "vm-hw-display")
                peek("hardware-machine", "vm-hw-machine")
                peek("hardware-scsihw", "vm-hw-scsihw")

                tap("device-scsi0")
                step("vm-hw-disk-menu")
                menuItem("编辑选项")
                step("vm-hw-disk-options")
                flip("disk-discard")
                save()
                finishTask("vm-hw-disk-options-task")
                step("vm-hw-after-disk-options")
                device("scsi0", "扩容")
                step("vm-hw-disk-resize")
                cancelSheet()
                device("scsi0", "移动存储")
                step("vm-hw-disk-move")
                cancelSheet()

                device("ide2", "更换介质")
                step("vm-hw-cd")
                cancelSheet()
                device("ide2", "弹出")
                finishTask("vm-hw-cd-eject-task")
                step("vm-hw-after-eject")

                device("net0", "编辑")
                step("vm-hw-net")
                flip("net-link-down")
                save()
                step("vm-hw-after-net")

                device("unused0", "附加")
                step("vm-hw-attach")
                save()
                finishTask("vm-hw-attach-task")
                step("vm-hw-after-attach")

                tap("hardware-add", scrolling: false)
                step("vm-hw-add-menu")
                menuItem("硬盘")
                step("vm-hw-add-disk")
                save()
                finishTask("vm-hw-add-disk-task")
                step("vm-hw-after-add-disk")
                for (label, name) in [("CD/DVD 驱动器", "cd"), ("网络设备", "net"), ("TPM 状态", "tpm"), ("USB 设备", "usb"), ("串行端口", "serial"), ("音频设备", "audio")] {
                    tap("hardware-add", scrolling: false)
                    menuItem(label)
                    step("vm-hw-add-\(name)")
                    cancelSheet()
                }
                tap("hardware-add", scrolling: false)
                menuItem("网络设备")
                save()
                step("vm-hw-after-add-net")

                device("net1", "移除")
                step("vm-hw-remove-alert")
                app.alerts.buttons["取消"].tap()
                step("vm-hw-remove-cancelled")
                device("net1", "移除")
                tap("hardware-remove-confirm", scrolling: false)
                settle(1.5)
                step("vm-hw-after-remove")
                app.swipeUp()
                step("vm-hw-bottom")
            }
        }
    }

    func testCTOptionsAndResources() {
        executionTimeAllowance = 1200
        inAppearance {
            launch()
            openGuest(201)
            tap("guest-options")
            XCTAssertTrue(element("option-startup").waitForExistence(timeout: 10), "options did not open")
            page("ct-options")
            if full {
                peek("option-startup", "ct-option-startup")
                peek("option-tty", "ct-option-tty")
                peek("option-cmode", "ct-option-cmode")
                peek("option-features", "ct-option-features")
                peek("option-entrypoint", "ct-option-entrypoint")
                tap("option-env")
                step("ct-option-env")
                tap("env-add", scrolling: false)
                step("ct-option-env-added-row")
                cancelSheet()
                peek("option-hostname", "ct-option-hostname")
                tap("option-dns-domain")
                step("ct-option-dns")
                let server = element("dns-server-field")
                server.tap()
                server.typeText("1.1.1.1, 9.9.9.9")
                step("ct-option-dns-typed")
                save()
                step("ct-options-after-dns")
                flip("option-toggle-onboot")
                step("ct-options-after-onboot")
                app.swipeUp()
                step("ct-options-bottom")
            }
            goBack()

            tap("guest-hardware")
            XCTAssertTrue(element("resource-memory").waitForExistence(timeout: 10), "resources did not open")
            page("ct-resources")
            if full {
                peek("resource-memory", "ct-res-memory")
                peek("resource-cpu", "ct-res-cpu")
                tap("volume-rootfs")
                step("ct-res-rootfs-menu")
                menuItem("编辑")
                step("ct-res-rootfs-edit")
                cancelSheet()
                rowMenu("volume-mp0", "编辑")
                step("ct-res-mp-edit")
                cancelSheet()
                rowMenu("volume-mp0", "扩容")
                step("ct-res-mp-resize")
                cancelSheet()
                rowMenu("volume-mp0", "移动存储")
                step("ct-res-mp-move")
                cancelSheet()
                rowMenu("volume-unused0", "附加")
                step("ct-res-attach")
                let attachPath = element("mount-path")
                attachPath.tap()
                attachPath.typeText("/srv/old")
                save()
                step("ct-res-after-attach")

                rowMenu("net-net0", "编辑")
                step("ct-res-net")
                app.buttons["静态"].firstMatch.tap()
                step("ct-res-net-static")
                cancelSheet()

                tap("resource-add", scrolling: false)
                step("ct-res-add-menu")
                menuItem("挂载点")
                step("ct-res-add-mount")
                let path = element("mount-path")
                path.tap()
                path.typeText("/data")
                step("ct-res-add-mount-filled")
                save()
                step("ct-res-after-add-mount")
                tap("resource-add", scrolling: false)
                menuItem("网络设备")
                step("ct-res-add-net")
                save()
                step("ct-res-after-add-net")

                rowMenu("volume-mp0", "分离")
                step("ct-res-detach-alert")
                app.alerts.buttons["取消"].tap()
                step("ct-res-detach-cancelled")
                rowMenu("volume-mp0", "分离")
                tap("resource-remove-confirm", scrolling: false)
                settle(1.5)
                step("ct-res-after-detach")
                app.swipeUp()
                step("ct-res-bottom")
            }
        }
    }
}

final class OptionsHardwareScreenshotsDark: OptionsHardwareScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}
