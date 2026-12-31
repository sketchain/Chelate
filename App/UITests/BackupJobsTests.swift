import XCTest

/// Datacenter 「备份作业」: list, detail, every editor page, create / edit / switch off / run /
/// delete with both answers of each confirmation, in light and dark, plus a read-only account.
class BackupJobsScreenshots: ScreenshotTestCase {
    private var counter = 0

    private func shot(_ name: String) {
        counter += 1
        settle(1.2)
        snapshot(String(format: "8%02d-%@", counter, name))
    }

    private func openJobs(_ extra: [String] = []) {
        launch(extra, openOverview: false)
        XCTAssertTrue(element("home-title").waitForExistence(timeout: 15), "home did not load")
        tap("home-datacenter", opening: app.navigationBars["数据中心"], "datacenter did not open")
        tap("datacenter-backup", opening: element("backup-job-backup-nightly"), "backup jobs did not open")
    }

    private func answer(_ label: String) {
        let button = app.alerts.firstMatch.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), "missing alert button \(label)")
        button.tap()
        settle(1)
    }

    private func menuItem(_ label: String) {
        // The same words can also be a value in the form behind the menu: take the one on top.
        let items = app.buttons.matching(NSPredicate(format: "label == %@", label))
        let deadline = Date().addingTimeInterval(8)
        var item: XCUIElement?
        while item == nil && Date() < deadline {
            item = items.allElementsBoundByIndex.first { $0.isHittable }
            if item == nil { settle(0.4) }
        }
        guard let item else { return XCTFail("missing menu item \(label)") }
        item.tap()
        settle(1)
    }

    /// Scrolls until the element is clear of the bars at both ends.
    private func reveal(_ identifier: String) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<5 where !target.waitForExistence(timeout: 2) { dragContent(up: true) }
        XCTAssertTrue(target.waitForExistence(timeout: 8), "missing \(identifier)")
        for _ in 0..<5 {
            guard let frame = try? target.snapshot().frame else { break }
            if frame.midY > app.frame.maxY - 110 { dragContent(up: true) } else if frame.midY < 140 { dragContent(up: false) } else { break }
        }
        waitUntilStill(target)
        return target
    }

    /// Taps a control that should be off and checks that nothing opens. (`isEnabled` can't tell:
    /// a toolbar button's container has the same identifier and always reads as enabled.)
    private func assertOff(_ identifier: String, opens: @autoclosure () -> XCUIElement, _ message: String) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "missing \(identifier)")
        waitUntilStill(target)
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        settle(2)
        XCTAssertFalse(opens().exists, message)
    }

    /// Taps the switch at the right edge of a toggle row.
    private func flip(_ identifier: String) {
        reveal(identifier).coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        settle(1)
    }

    /// Opens a menu picker of a form and picks `option` (pickers read as disabled to XCUITest).
    private func pick(_ identifier: String, _ option: String) {
        reveal(identifier).coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        menuItem(option)
    }

    /// Replaces a field's text and closes the keyboard.
    private func type(_ identifier: String, _ text: String) {
        let field = reveal(identifier)
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24) + text + "\n")
        settle(0.8)
    }

    private func back() {
        // The page under a sheet keeps its own back button in the tree: the last one is on top.
        let buttons = app.navigationBars.buttons.matching(identifier: "BackButton")
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 5), "no back button")
        buttons.element(boundBy: buttons.count - 1).tap()
        settle(1)
    }

    /// Waits for a sheet to close: rows under it read as disabled until then.
    private func waitClosed(_ identifier: String) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element(identifier))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 12), .completed, "\(identifier) did not close")
        settle(1)
    }

    private func finishTask(_ name: String) {
        let done = app.navigationBars["任务进度"].buttons["完成"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 25), "task did not finish")
        shot(name)
        done.tap()
        settle(1.5)
    }

    private var taskSheet: XCUIElement { app.navigationBars["任务进度"].firstMatch }

    // MARK: Tests

    func testListAndDetail() {
        executionTimeAllowance = 1200
        inAppearance {
            openJobs()
            shot("backup-jobs")

            tap("backup-uncovered", opening: element("uncovered-101"), "uncovered guests did not open")
            shot("uncovered-guests")
            back()

            tap("backup-simulator", opening: element("schedule-presets"), "simulator did not open")
            shot("simulator-empty")
            tap("schedule-presets")
            shot("simulator-presets")
            let preset = app.buttons.matching(NSPredicate(format: "label CONTAINS 'mon..fri 00:00'")).firstMatch
            XCTAssertTrue(preset.waitForExistence(timeout: 5), "missing preset")
            preset.tap()
            settle(2)
            shot("simulator-result")
            type("schedule-field", "abc")
            XCTAssertTrue(app.staticTexts["计划格式不对"].firstMatch.waitForExistence(timeout: 8), "bad schedule not reported")
            shot("simulator-invalid")
            tap("simulator-done", scrolling: false)
            waitClosed("simulator-done")

            // Swipe right: switch the weekly job on.
            let weekly = element("backup-job-backup-weekly")
            weekly.swipeRight()
            shot("job-swipe-enable")
            menuItem("启用")
            settle(1.5)
            XCTAssertFalse(app.staticTexts["已停用"].exists, "job still off")

            tap("backup-job-backup-nightly", opening: element("backup-job-enabled"), "job page did not open")
            settle(1.5)
            shot("job-detail")
            flip("backup-job-enabled")
            shot("job-detail-off")
            flip("backup-job-enabled")

            // Run now: cancel starts nothing; confirm opens the progress (only `pve` has guests).
            tap("backup-job-run")
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8), "no confirmation")
            shot("run-alert")
            answer("取消")
            settle(2)
            XCTAssertFalse(taskSheet.exists, "cancel started a backup")
            tap("backup-job-run")
            answer("现在运行")
            finishTask("run-task")

            let guest = element("backup-guest-100")
            for _ in 0..<4 where !guest.exists || !guest.isHittable { app.swipeUp() }
            app.staticTexts["debian-web"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'scsi0'")).firstMatch.waitForExistence(timeout: 5), "no disks shown")
            settle(1)
            shot("job-detail-guests")
            app.swipeUp()
            shot("job-detail-lower")
            app.swipeUp()
            app.swipeUp()
            shot("job-detail-bottom")

            // Delete from the job page: cancel keeps it, confirm goes back to the list.
            tap("backup-job-delete")
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8), "no confirmation")
            shot("delete-alert")
            answer("取消")
            XCTAssertTrue(element("backup-job-delete").exists, "cancel left the page")
            tap("backup-job-delete")
            answer("删除作业")
            waitClosed("backup-job-delete")
            XCTAssertTrue(weekly.waitForExistence(timeout: 8), "did not return to the list")
            XCTAssertFalse(element("backup-job-backup-nightly").exists, "job still listed")
            shot("jobs-after-delete")

            // The weekly job shows options the app can't edit.
            tap("backup-job-backup-weekly", opening: element("backup-job-enabled"), "job page did not open")
            for _ in 0..<5 { app.swipeUp() }
            shot("job-other-options")
        }
    }

    func testCreateEditRun() {
        executionTimeAllowance = 1500
        inAppearance {
            openJobs()
            tap("backup-job-add", scrolling: false)
            XCTAssertTrue(element("job-storage").waitForExistence(timeout: 12), "form did not open")
            shot("new-job")
            // Saving a form without guests and schedule does nothing.
            assertOff("edit-save", opens: app.alerts.firstMatch, "an empty form was sent")
            XCTAssertTrue(element("job-storage").exists, "an empty form was saved")
            pick("job-storage", "pbs")
            shot("new-job-pbs")
            pick("job-storage", "nas")
            pick("job-compress", "GZIP（好）")
            pick("job-node", "pve")
            tap("schedule-field")
            app.typeText("mon..fri 02:30\n")
            settle(2)
            shot("new-job-schedule")

            // Guests: search, select all, review.
            tap("job-guests")
            XCTAssertTrue(element("picker-guest-100").waitForExistence(timeout: 8), "guest list did not open")
            shot("guests-none")
            tap("picker-guest-101")
            tap("picker-guest-201")
            flip("picker-only-selected")
            shot("guests-selected")
            back()

            tap("job-notification")
            shot("page-notification")
            app.staticTexts["使用 sendmail 发送电子邮件（旧版）"].firstMatch.tap()
            type("job-mailto", "admin@example.com")
            pick("job-mailnotification", "仅在失败时")
            shot("page-notification-mail")
            back()

            tap("job-retention")
            shot("page-retention")
            reveal("job-keep-daily").coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            app.typeText("7")
            shot("page-retention-filled")
            back()

            tap("job-notes")
            shot("page-notes")
            back()

            tap("job-advanced")
            shot("page-advanced")
            let bandwidth = element("job-bwlimit")
            bandwidth.tap()
            app.typeText("50")
            app.swipeUp()
            flip("job-fleecing")
            pick("job-fleecing-storage", "local-zfs")
            shot("page-advanced-filled")
            back()
            shot("new-job-filled")

            // Cancel asks first.
            tap("edit-cancel", scrolling: false)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8), "no discard question")
            shot("discard-alert")
            answer("继续编辑")
            tap("edit-save", scrolling: false)
            waitClosed("edit-save")
            let created = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'backup-job-backup-' AND label CONTAINS 'mon..fri 02:30'")).firstMatch
            XCTAssertTrue(created.waitForExistence(timeout: 10), "new job missing")
            shot("jobs-after-create")

            // Edit the weekly job: every guest on every node, so it runs on both nodes.
            element("backup-job-backup-weekly").press(forDuration: 1.2)
            shot("job-menu")
            menuItem("编辑")
            XCTAssertTrue(element("job-storage").waitForExistence(timeout: 12), "form did not open")
            settle(1.5)
            shot("edit-job")
            // Nothing changed yet: cancel closes without asking.
            tap("edit-cancel", scrolling: false)
            waitClosed("edit-cancel")
            element("backup-job-backup-weekly").press(forDuration: 1.2)
            menuItem("编辑")
            XCTAssertTrue(element("job-node").waitForExistence(timeout: 12), "form did not open")
            settle(1.5)
            pick("job-node", "所有")
            pick("job-selection-mode", "基于资源池")
            shot("edit-job-pool")
            pick("job-selection-mode", "所有")
            shot("edit-job-all")
            tap("edit-save", scrolling: false)
            waitClosed("edit-save")
            shot("jobs-after-edit")

            // Run from the list: cancel, then confirm; one line per node.
            element("backup-job-backup-weekly").press(forDuration: 1.2)
            menuItem("现在运行")
            shot("run-all-alert")
            answer("取消")
            settle(2)
            XCTAssertFalse(element("backup-run-pve").exists || taskSheet.exists, "cancel started a backup")
            element("backup-job-backup-weekly").press(forDuration: 1.2)
            menuItem("现在运行")
            answer("现在运行")
            XCTAssertTrue(element("backup-run-pve").waitForExistence(timeout: 12), "no run report")
            XCTAssertTrue(element("backup-run-pve2").exists, "second node missing")
            shot("run-report")
            tap("backup-run-pve", scrolling: false)
            finishTask("run-report-task")
            tap("backup-run-done", scrolling: false)
            waitClosed("backup-run-done")

            // Delete with a swipe: cancel, then confirm.
            created.swipeLeft()
            menuItem("删除")
            shot("swipe-delete-alert")
            answer("取消")
            XCTAssertTrue(created.exists, "cancel deleted the job")
            created.swipeLeft()
            menuItem("删除")
            answer("删除作业")
            XCTAssertTrue(created.waitForNonExistence(timeout: 10), "job still listed")
        }
    }

    /// An account with only audit privileges: everything is readable, nothing can be changed.
    func testReadOnly() {
        inAppearance {
            openJobs(["-ChelateDemoReadOnly"])
            settle(1.5)
            assertOff("backup-job-add", opens: element("job-storage"), "add works without Sys.Modify")
            shot("readonly-jobs")
            tap("backup-job-backup-nightly", opening: element("backup-job-enabled"), "job page did not open")
            settle(1.5)
            shot("readonly-detail")
            assertOff("backup-job-edit", opens: element("job-storage"), "edit works without Sys.Modify")
            assertOff("backup-job-run", opens: app.alerts.firstMatch, "run works without VM.Backup")
            flip("backup-job-enabled")
            XCTAssertFalse(app.staticTexts["已停用"].exists, "the switch works without Sys.Modify")
        }
    }
}

final class BackupJobsScreenshotsDark: BackupJobsScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}
