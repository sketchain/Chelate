import XCTest

/// Swiping a row to 「删除」 and answering 「取消」 must leave the row in the list. A swipe button
/// with `role: .destructive` makes the list take the row out right away, before the question is
/// answered, and it stays out after 「取消」 (docs/ui-guidelines.md). One check per list.
class SwipeDeleteCancelTests: ScreenshotTestCase {
    /// The list cells holding an element with this identifier (a row view's identifier can also
    /// land on the texts and icons inside it, and a swipe on a small icon does not open the actions).
    private func rows(_ identifier: String) -> XCUIElementQuery {
        let own = app.cells.matching(identifier: identifier)
        _ = own.firstMatch.waitForExistence(timeout: 2)
        return own.count > 0 ? own : app.cells.containing(NSPredicate(format: "identifier == %@", identifier))
    }

    /// Taps the first element with this label, scrolling down to it first.
    private func tapLabel(_ label: String) {
        let target = app.buttons[label].firstMatch
        for _ in 0..<6 where !(target.exists && target.isHittable) { dragContent(up: true) }
        XCTAssertTrue(target.waitForExistence(timeout: 10), "missing \(label)")
        waitUntilStill(target)
        target.tap()
    }

    /// Scrolls until the row is clear of the bars.
    private func reveal(_ row: XCUIElement) {
        for _ in 0..<6 where !row.waitForExistence(timeout: 2) { dragContent(up: true) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing row")
        for _ in 0..<5 {
            guard let frame = try? row.snapshot().frame else { break }
            if frame.midY > app.frame.maxY - 140 { dragContent(up: true) } else if frame.midY < 160 { dragContent(up: false) } else { break }
        }
        waitUntilStill(row)
    }

    /// Swipes the first row left, taps 「删除」, answers 「取消」 and checks that the row is still
    /// there: same number of rows, and the row itself visible at full height.
    private func cancelKeepsRow(_ identifier: String, _ name: String) {
        let list = rows(identifier)
        let row = list.firstMatch
        reveal(row)
        let before = list.count
        let label = row.staticTexts.firstMatch.label
        let band = row.frame
        row.swipeLeft()
        // The swipe action in this row's band, not another 「删除…」 button of the page.
        let candidates = app.buttons.matching(NSPredicate(format: "label == '删除'"))
        var delete: XCUIElement?
        let deadline = Date().addingTimeInterval(5)
        while delete == nil && Date() < deadline {
            delete = candidates.allElementsBoundByIndex.first { $0.isHittable && abs($0.frame.midY - band.midY) < max(band.height, 44) }
            if delete == nil { settle(0.3) }
        }
        guard let delete else { return XCTFail("\(name): missing swipe action 删除 in the row") }
        delete.tap()
        let cancel = app.alerts.firstMatch.buttons["取消"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "\(name): no confirmation after 删除")
        snapshot("swipe-\(name)-alert")
        cancel.tap()
        settle(1.5)
        snapshot("swipe-\(name)-after-cancel")
        XCTAssertEqual(list.count, before, "\(name): a row went missing after 取消")
        let same = list.containing(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(same.exists, "\(name): \(label) gone after 取消")
        let frame = same.exists ? same.frame : .zero
        XCTAssertTrue(frame.height > 20 && same.isHittable, "\(name): \(label) no longer shown after 取消 (frame \(frame))")
    }

    func testSnapshotRow() {
        inAppearance {
            launch()
            tap("guest-100")
            XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10), "guest did not open")
            tapLabel("快照")
            cancelKeepsRow("snapshot-row", "snapshot")
        }
    }

    func testBackupRow() {
        inAppearance {
            launch()
            // Container 200: none of its demo backups is protected (a protected one only says 好).
            tap("guest-200")
            XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10), "guest did not open")
            cancelKeepsRow("backup-row", "backup")
        }
    }

    func testStorageRow() {
        inAppearance {
            launch()
            tap("storage-local")
            cancelKeepsRow("storage-item", "storage")
        }
    }

    func testBackupJobRow() {
        inAppearance {
            launch(openOverview: false)
            tap("home-datacenter")
            tap("datacenter-backup")
            cancelKeepsRow("backup-job-backup-nightly", "backup-job")
        }
    }
}
