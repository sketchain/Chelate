import XCTest

/// VM 「Cloud-Init」 page and storage upload / delete: every editor, both paths of every
/// confirmation (cancel and confirm), the upload progress and its stop. Light: page shots only.
class CloudInitStorageScreenshots: ScreenshotTestCase {
    private var full: Bool { appearance == .dark }
    private var counter = 0

    private func page(_ name: String) {
        counter += 1
        settle()
        snapshot(String(format: "7%02d-%@", counter, name))
    }

    private func step(_ name: String) {
        guard full else { return }
        counter += 1
        settle(1)
        snapshot(String(format: "7%02d-%@", counter, name))
    }

    private func openGuest(_ vmid: Int) {
        tap("guest-\(vmid)")
        XCTAssertTrue(element("guest-charts").waitForExistence(timeout: 10))
    }

    private func peek(_ identifier: String, _ name: String) {
        tap(identifier)
        XCTAssertTrue(app.buttons["edit-cancel"].firstMatch.waitForExistence(timeout: 10), "\(identifier) did not open")
        step(name)
        closeEditor()
    }

    /// Closes an editor sheet with 取消, tapping again if it is still up: on a slow runner the
    /// first tap can be lost, and the rows under the sheet then read as disabled.
    private func closeEditor() {
        let cancel = app.buttons["edit-cancel"].firstMatch
        for _ in 0..<3 where cancel.exists {
            if cancel.isHittable { cancel.tap() }
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: cancel)
            if XCTWaiter.wait(for: [gone], timeout: 8) == .completed { break }
        }
        XCTAssertFalse(cancel.exists, "editor did not close")
        settle(1)
    }

    private func save() {
        tap("edit-save", scrolling: false)
        settle(1.5)
    }

    private func alertButton(_ label: String) -> XCUIElement {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 8), "alert for \(label) did not appear")
        return alert.buttons[label].firstMatch
    }

    private func answer(_ label: String) {
        let button = alertButton(label)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "missing alert button \(label)")
        button.tap()
        settle(1)
    }

    /// Swipes a row left and taps the action.
    private func swipe(_ row: XCUIElement, _ action: String) {
        XCTAssertTrue(row.waitForExistence(timeout: 10), "missing row for \(action)")
        row.swipeLeft()
        let button = app.buttons[action].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "missing swipe action \(action)")
        button.tap()
    }

    /// Scrolls the list back to the top: after visiting lower rows, the first rows sit under the
    /// navigation bar and a tap there lands on the bar.
    private func toTop() {
        app.swipeDown()
        app.swipeDown()
        settle(0.8)
    }

    /// A menu-style Picker in a Form reports `isEnabled == false` to XCUITest although it works:
    /// tap the right side of its row by coordinate.
    private func openPicker(_ identifier: String) {
        let picker = element(identifier)
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "missing \(identifier)")
        waitUntilStill(picker)
        picker.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        settle(1)
    }

    private func replaceText(_ identifier: String, _ text: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 8), "missing \(identifier)")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24) + text)
    }

    private func finishTask(_ name: String, timeout: TimeInterval = 15) {
        let done = app.buttons["完成"].firstMatch
        let background = app.buttons["后台运行"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: timeout) || background.exists, "task sheet did not open")
        step(name)
        if done.exists { done.tap() } else { background.tap() }
        settle(1.5)
    }

    func testCloudInit() {
        executionTimeAllowance = 1200
        inAppearance {
            launch()
            openGuest(100)
            tap("guest-cloudinit")
            XCTAssertTrue(element("cloudinit-user").waitForExistence(timeout: 10), "Cloud-Init did not open")
            page("vm-cloudinit")
            if full {
                peek("cloudinit-user", "ci-user")
                peek("cloudinit-password", "ci-password")
                peek("cloudinit-dns-domain", "ci-dns")
                peek("cloudinit-sshkeys", "ci-sshkeys")
                peek("cloudinit-ipconfig0", "ci-ipconfig0")

                toTop()
                tap("cloudinit-user", opening: element("cloudinit-user-field"), "user editor did not open")
                replaceText("cloudinit-user-field", "admin")
                step("ci-user-typed")
                save()
                step("ci-after-user")

                toTop()
                tap("cloudinit-password", opening: element("cloudinit-password-field"), "password editor did not open")
                replaceText("cloudinit-password-field", "secret")
                replaceText("cloudinit-password-confirm", "secreT")
                step("ci-password-mismatch")
                replaceText("cloudinit-password-confirm", "secret")
                save()

                tap("cloudinit-sshkeys")
                let editor = element("cloudinit-sshkeys-field")
                XCTAssertTrue(editor.waitForExistence(timeout: 8))
                editor.tap()
                editor.typeText("\nnot a key")
                step("ci-sshkeys-invalid")
                closeEditor()

                tap("cloudinit-ipconfig0")
                let v4 = element("cloudinit-ipv4-mode")
                XCTAssertTrue(v4.waitForExistence(timeout: 8))
                waitUntilStill(v4)
                v4.buttons["DHCP"].firstMatch.tap()
                // Let the address rows leave before the next tap: on a slow runner the tap
                // right after waited forever for the app to go idle.
                settle(1.5)
                let v6 = element("cloudinit-ipv6-mode")
                waitUntilStill(v6)
                v6.buttons["静态"].firstMatch.tap()
                settle(1)
                replaceText("cloudinit-ipv6", "2001:db8::20/64")
                step("ci-ipconfig-edited")
                save()
                step("ci-after-ipconfig")

                toTop()
                swipe(element("cloudinit-password"), "移除")
                step("ci-remove-password-alert")
                answer("取消")
                swipe(element("cloudinit-password"), "移除")
                answer("移除“密码”")
                step("ci-after-remove-password")

                tap("cloudinit-regenerate")
                _ = alertButton("好")
                step("ci-regenerated")
                answer("好")
                app.swipeUp()
                step("ci-bottom")
            }
            // VM without a CloudInit drive.
            app.navigationBars.buttons.firstMatch.tap()
            settle(1)
            app.navigationBars.buttons.firstMatch.tap()
            settle(1)
            openGuest(101)
            tap("guest-cloudinit")
            XCTAssertTrue(element("cloudinit-no-drive").waitForExistence(timeout: 10), "no-drive state missing")
            page("vm-cloudinit-no-drive")
        }
    }

    func testStorageUploadDelete() {
        executionTimeAllowance = 1200
        inAppearance {
            launch()
            tap("storage-local")
            XCTAssertTrue(element("storage-upload").waitForExistence(timeout: 10), "storage page did not open")
            page("storage-local")
            tap("storage-upload")
            XCTAssertTrue(element("upload-pick").waitForExistence(timeout: 10), "upload sheet did not open")
            page("upload-empty")
            tap("upload-pick")
            XCTAssertTrue(element("upload-filename").waitForExistence(timeout: 8), "file not picked")
            page("upload-picked")
            guard full else { return }

            // Checksum: wrong length, then none.
            openPicker("upload-checksum-algorithm")
            let sha = app.buttons["SHA256"].firstMatch
            if sha.waitForExistence(timeout: 5) { sha.tap() }
            replaceText("upload-checksum", "abc123")
            step("upload-checksum-invalid")
            openPicker("upload-checksum-algorithm")
            let none = app.buttons["不校验"].firstMatch
            if none.waitForExistence(timeout: 5) { none.tap() }
            settle(1)

            // Wrong extension disables 上传.
            replaceText("upload-filename", "alpine.txt")
            step("upload-bad-name")
            replaceText("upload-filename", "alpine-virt-3.22.2-x86_64.iso")

            // 取消 with a file picked asks first.
            tap("upload-cancel", scrolling: false)
            step("upload-discard-alert")
            answer("继续编辑")

            // Upload, ask to stop, keep going, finish.
            tap("upload-start", scrolling: false)
            XCTAssertTrue(element("upload-progress").waitForExistence(timeout: 8), "no progress")
            step("upload-progress")
            tap("upload-stop")
            step("upload-stop-alert")
            answer("继续上传")
            // The demo upload takes about 30 s.
            finishTask("upload-task", timeout: 60)
            step("storage-after-upload")

            // Second upload: stop it, then discard.
            tap("storage-upload")
            tap("upload-pick")
            tap("upload-start", scrolling: false)
            XCTAssertTrue(element("upload-progress").waitForExistence(timeout: 8), "no progress")
            tap("upload-stop")
            answer("停止上传")
            step("upload-stopped")
            tap("upload-cancel", scrolling: false)
            answer("放弃")

            // Delete an ISO: cancel, then confirm.
            let row = app.descendants(matching: .any).matching(identifier: "storage-item")
                .matching(NSPredicate(format: "label CONTAINS 'virtio-win'")).firstMatch
            swipe(row, "删除")
            step("delete-alert")
            answer("取消")
            swipe(row, "删除")
            answer("删除“virtio-win-0.1.285.iso”")
            finishTask("delete-task")
            step("storage-after-delete")

            // Long press menu on a template.
            let template = app.descendants(matching: .any).matching(identifier: "storage-item")
                .matching(NSPredicate(format: "label CONTAINS 'alpine-3.22'")).firstMatch
            XCTAssertTrue(template.waitForExistence(timeout: 8))
            template.press(forDuration: 1.2)
            step("template-menu")
            app.buttons["删除"].firstMatch.tap()
            step("template-delete-alert")
            answer("取消")
        }
    }
}

final class CloudInitStorageScreenshotsDark: CloudInitStorageScreenshots {
    override var appearance: XCUIDevice.Appearance { .dark }
}
