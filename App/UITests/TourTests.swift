import XCTest

// MARK: - All-controls tour
//
// Visits every page in demo mode and taps every visible, enabled control once, taking a
// screenshot of each page viewport ("base") and after every tap ("after"). Alerts that open are
// screenshotted, and every alert button is tried (the page is restored between buttons). Menus
// and pickers that open are explored one item at a time. Sheets and pushed pages are only
// screenshotted (their own pages are separate entries in the page list).
//
// Dark appearance runs the full tour; light only takes the base screenshots of every page.
//
// Screenshot names: T<page>-<page name>-<seq>-<control>[-<what>]-<dark|light>. A text log per
// page ("tourlog-…") lists every control, what happened and how the page was restored, plus
// controls that were skipped (disabled, over the per-page cap, or menu items over the cap).

/// How to recognize that a navigation step arrived.
enum TourMarker {
    /// An element with this accessibility identifier is hittable.
    case id(String)
    /// A navigation bar with this title is hittable.
    case nav(String)
    /// Wizard step bar item `wizard-step-<n>` is the selected one.
    case step(Int)
    /// This identifier is gone (used for pages without a marker of their own, e.g. consoles).
    case gone(String)
    case all([TourMarker])
}

struct TourStep {
    let label: String
    let marker: TourMarker
    let action: (TourTestCase) -> Void
}

struct TourPage {
    let name: String
    let steps: [TourStep]
    var maxControls = 100
    /// Seconds of taps for this page, when it needs more than the test's `pageBudget`.
    var budget: TimeInterval?
    /// Extra gestures (long press, swipe actions) run after the tap tour, on the page at rest.
    var extras: ((TourTestCase, TourPage) -> Void)?
}

/// One control found in a snapshot.
struct TourControl {
    let key: String
    let slug: String
    let type: XCUIElement.ElementType
    let frame: CGRect
    let enabled: Bool
    let label: String
    var underNav = false        // a content row hidden under the front navigation bar
}

/// The parts of one accessibility snapshot the tour needs.
struct TourScreen {
    var controls: [TourControl] = []        // leaf controls in the content area
    var allControls: [TourControl] = []     // leaf controls anywhere in the window
    var alertButtons: [TourControl] = []
    var alertTitle = ""
    var hasKeyboard = false
    var keyboardTop: CGFloat = .infinity
    var frontNavTitle = ""
    var frontNavFrame: CGRect = .zero
    var window: CGRect = .zero
    var fingerprint = ""
    /// The system file picker (Files' document browser) is up: not the app's, closed unexplored.
    var documentPicker = false
    var pickerCancel: TourControl?
    var hasAlert: Bool { !alertButtons.isEmpty || !alertTitle.isEmpty }
}

class TourTestCase: ScreenshotTestCase {
    /// Full tour (taps) or base screenshots only.
    var crawl: Bool { appearance == .dark }

    private(set) var log: [String] = []
    private var problems: [String] = []
    /// Where the tour is: the page step being replayed or the control being handled, so a failure
    /// that stops the test (a UI query timing out unwinds it) still says where it happened.
    private var activity = "starting"
    private var summaryWritten = false
    private var pageIndex = 0
    private var shotIndex = 0
    private var scrolls = 0
    private var currentPage: TourPage?
    /// The page keeps a keyboard up (a terminal): leave it instead of trying to dismiss it.
    private var keyboardStays = false
    /// Menu choices in effect on the page (opener → option), and the choices the current pass set
    /// up on purpose (reapplied when the page has to be reached again).
    private var menuState: [String: String] = [:]
    private var passState: [String: String] = [:]
    /// Controls seen on the page, and the menu choices in effect when each was first seen.
    private var seen: [String: TourControl] = [:]
    private var recipes: [String: [String: String]] = [:]
    /// Front navigation bar of the page at rest (title, frame).
    private var pageNavTitle = ""
    private var pageNavFrame: CGRect = .zero

    /// Seconds one page may spend on taps before the rest is listed as not covered.
    var pageBudget: TimeInterval = 600
    /// Seconds the whole test may run before the remaining pages are skipped (listed as problems),
    /// so it ends well inside `executionTimeAllowance`.
    var testBudget: TimeInterval = 2400
    /// Hard stop for taps on the current page: a page that starts just under `testBudget` would
    /// otherwise run on for up to `pageBudget` and hit `executionTimeAllowance` (the test then
    /// fails as timed out instead of reporting the rest as not covered).
    private var testEnd = Date.distantFuture

    override func setUp() {
        continueAfterFailure = true
        // Must stay under -maximum-test-execution-time-allowance in scripts/ci-build.sh.
        executionTimeAllowance = 3000
    }

    // MARK: Running

    func runTour(_ pages: [(Int, TourPage)]) {
        // The tour crawls every control and is meant to produce screenshots and a list of
        // problems to look at; what it finds is reported (expected failures, listed in the CI
        // summary) instead of failing the run. The screenshot tests are the strict checks.
        XCTExpectFailure("tour problems are reported, not gating", options: .nonStrict())
        XCUIDevice.shared.appearance = appearance
        let started = Date()
        testEnd = started.addingTimeInterval(min(testBudget + pageBudget, executionTimeAllowance - 300))
        for (index, page) in pages {
            if Date().timeIntervalSince(started) > testBudget {
                problems.append("\(page.name): skipped, test time budget reached")
                continue
            }
            pageIndex = index
            shotIndex = 0
            scrolls = 0
            keyboardStays = false
            menuState = [:]
            passState = [:]
            currentPage = page
            log = ["# \(page.name) (\(appearanceSuffix), \(crawl ? "full tour" : "base only"))"]
            activity = "reaching the page"
            let pageStart = Date()
            // One retry: a launch can stall on a step now and then.
            if reach(page) || reach(page) {
                let rest = capture()
                pageNavTitle = rest.frontNavTitle
                pageNavFrame = rest.frontNavFrame
                if crawl { explore(page) } else { baseShots(page) }
            } else {
                problems.append("\(page.name): page not reachable")
                shot("unreachable")
            }
            log.append("page time \(Int(Date().timeIntervalSince(pageStart)))s")
            addPageLog()
        }
        app?.terminate()
        XCUIDevice.shared.appearance = .light
        addSummary(total: Int(Date().timeIntervalSince(started)))
        if !problems.isEmpty {
            XCTFail("tour problems:\n" + problems.joined(separator: "\n"))
        }
    }

    func note(_ line: String) { log.append(line) }

    private func addPageLog() {
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = String(format: "tourlog-T%02d-%@-%@", pageIndex, currentPage?.name ?? "page", appearanceSuffix)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func addSummary(total: Int?) {
        let head = total.map { "total \($0)s" } ?? "stopped early"
        let summary = XCTAttachment(string: ([head] + problems).joined(separator: "\n"))
        summary.name = "tourlog-summary-\(String(describing: type(of: self)))-\(name.split(separator: " ").last?.dropLast() ?? "")"
        summary.lifetime = .keepAlways
        add(summary)
        summaryWritten = true
    }

    /// Every issue (also the ones swallowed by the tour's expected-failure scope) becomes a page
    /// problem naming the page and the step or control, so the CI summary says what went wrong.
    override func record(_ issue: XCTIssue) {
        let text = issue.compactDescription
        if !text.hasPrefix("tour problems") {
            let page = currentPage?.name ?? "before the first page"
            problems.append("\(page): failed while \(activity): \(text)")
            log.append("  !! failed while \(activity): \(text)")
        }
        super.record(issue)
    }

    override func tearDown() {
        // A failure that unwinds the test skips the end of runTour: still publish what we have.
        if !summaryWritten, currentPage != nil {
            problems.append("\(currentPage?.name ?? "page"): test stopped while \(activity); later pages not run")
            addPageLog()
            addSummary(total: nil)
            app?.terminate()
        }
        super.tearDown()
    }

    func shot(_ what: String) {
        shotIndex += 1
        let page = currentPage?.name ?? "page"
        let name = String(format: "T%02d-%@-%03d-%@-%@", pageIndex, page, shotIndex, what, appearanceSuffix)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: Navigation

    func freshLaunch() {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-ChelateDemo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                              "-ChelateDemoTheme", appearance == .dark ? "dark" : "light"]
        app.launch()
        _ = element("home-title").waitForExistence(timeout: 15)
        dismissSystemBanners()
        pause(1)
    }

    /// Fresh launch and every navigation step of the page.
    @discardableResult
    func reach(_ page: TourPage) -> Bool {
        // A cold launch on the hosted simulator now and then misses its first taps: one retry.
        for attempt in 0..<2 {
            freshLaunch()
            if replay(page, from: 0) { return true }
            if attempt == 0 { note("  ! retrying from a fresh launch") }
        }
        return false
    }

    func replay(_ page: TourPage, from start: Int) -> Bool {
        for index in start..<page.steps.count {
            let step = page.steps[index]
            activity = "step \(index) \"\(step.label)\""
            step.action(self)
            if !waitFor(step.marker, timeout: 12) {
                note("  ! step \(index) \"\(step.label)\" did not arrive")
                return false
            }
        }
        pause(1.2)
        return true
    }

    func waitFor(_ marker: TourMarker, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if isAt(marker) { return true }
            pause(0.4)
        } while Date() < deadline
        return false
    }

    func isAt(_ marker: TourMarker) -> Bool {
        switch marker {
        case .id(let id):
            // Present with a real frame is enough: a page's marker may sit below the fold
            // (e.g. the guest page's charts), and pages left behind in a stack drop out of the tree.
            return frameOf(element(id)) != nil
        case .nav(let title):
            let bar = app.navigationBars[title]
            return visible(bar)
        case .step(let index):
            // Exactly this step is the selected one (a stale selected trait on another step would
            // otherwise make every step look current, and a tour that wandered off never returns).
            let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'wizard-step-' AND selected == true"))
            let ids = selected.allElementsBoundByIndex.compactMap { try? $0.snapshot().identifier }
            return ids == ["wizard-step-\(index)"]
        case .gone(let id):
            return !element(id).exists
        case .all(let markers):
            return markers.allSatisfy(isAt)
        }
    }

    /// Back to the page at rest (nothing presented, same scroll position). Returns how.
    @discardableResult
    func restore(_ page: TourPage) -> String {
        guard let last = page.steps.last?.marker else { return "none" }
        var how: [String] = []
        var keyboardTries = 0
        for attempt in 0..<6 {
            let screen = capture()
            // A sheet (or a menu) over the page: the page's marker is still in the tree below it.
            let covered = !pageNavTitle.isEmpty
                && (screen.frontNavTitle != pageNavTitle || screen.frontNavFrame.minY > pageNavFrame.minY + 20)
            if screen.hasAlert {
                let cancel = screen.alertButtons.first { ["取消", "继续编辑", "好", "关闭", "Cancel", "OK", "不允许", "Don’t Allow"].contains($0.label) }
                    ?? screen.alertButtons.last
                if let cancel {
                    tapAt(cancel)
                    how.append("alert:\(cancel.label)")
                    pause(0.6)
                    continue
                }
            }
            if screen.hasKeyboard {
                // Some pages keep a keyboard up (a terminal, a multi-line field that takes Return):
                // after two tries, a keyboard over the page at rest is fine (and stays fine).
                if (keyboardStays || keyboardTries >= 2) && !covered && isAt(last) {
                    keyboardStays = true
                    how.append("keyboard stays")
                    return how.joined(separator: ",")
                }
                if keyboardTries < 2 && !keyboardStays {
                    keyboardTries += 1
                    dismissKeyboard()
                    how.append("keyboard")
                    continue
                }
                // The keyboard won't go and something covers the page: deal with that below.
            }
            if isAt(last) && !covered {
                return how.isEmpty ? "in place" : how.joined(separator: ",")
            }
            // A wizard on another step (its step bar was tapped): jump back with the step bar.
            if !covered, let target = Self.wizardStep(last), !isAt(.step(target)) {
                let button = element("wizard-step-\(target)")
                if frameOf(button) != nil && button.isEnabled {
                    tapCenter(button)
                    pause(0.8)
                    how.append("step bar")
                    continue
                }
            }
            // A step further up the path is showing: replay the rest (then the scroll position).
            // Not while a sheet sits over it (e.g. the task progress sheet after 备份): the steps
            // below the sheet are still in the tree, but their taps would land on the sheet.
            let sheetOver = !pageNavTitle.isEmpty && screen.frontNavFrame.minY > pageNavFrame.minY + 20
            // A page pushed over ours inside the same sheet (a form's sub-page): the steps before
            // the sheet are still in the tree, so go back first instead of replaying from them.
            let backToPage = app.navigationBars.buttons["BackButton"]
            if covered, !sheetOver, screen.frontNavTitle != pageNavTitle, visible(backToPage), backToPage.label == pageNavTitle {
                tapCenter(backToPage)
                how.append("back")
                pause(0.8)
                continue
            }
            if !sheetOver, let reached = (0..<page.steps.count - 1).reversed().first(where: { isAt(page.steps[$0].marker) }) {
                if replay(page, from: reached + 1) {
                    reapplyPosition()
                    how.append("replay from \(reached + 1)")
                    if isAt(last) { return how.joined(separator: ",") }
                } else {
                    // The app's state no longer leads to the page (e.g. the server was deleted).
                    how.append("replay failed")
                    break
                }
            }
            let isSheet = screen.frontNavFrame.minY > pageNavFrame.minY + 20
            let elsewhere = screen.frontNavTitle != pageNavTitle || isSheet
            let back = app.navigationBars.buttons["BackButton"]
            if elsewhere && isSheet {
                if attempt < 2, let close = screen.allControls.first(where: { ["取消", "关闭", "完成", "后台运行", "Close", "Cancel", "Done"].contains($0.label) && screen.frontNavFrame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }) {
                    tapAt(close)
                    how.append("close:\(close.label)")
                } else {
                    swipeSheetDown(screen)
                    how.append("swipe down")
                }
            } else if screen.frontNavTitle.isEmpty && !pageNavTitle.isEmpty {
                // A menu or picker list over the bar: tap outside it.
                neutralTap(screen)
                how.append("neutral tap")
            } else if elsewhere && visible(back) {
                tapCenter(back)
                how.append("back")
            } else if attempt % 2 == 0 {
                neutralTap(screen)
                how.append("neutral tap")
            } else {
                swipeSheetDown(screen)
                how.append("swipe down")
            }
            pause(0.8)
            // Taps beside and swipes that change nothing: start over instead of trying on.
            if attempt >= 2, how.suffix(3).allSatisfy({ $0 == "neutral tap" || $0 == "swipe down" }) { break }
        }
        how.append("relaunch")
        if !reach(page) {
            problems.append("\(page.name): lost the page and could not reach it again (after: \(how.joined(separator: ",")))")
            note("  ! could not reach the page again")
            shot("lost-page")
        }
        reapplyPosition()
        return how.joined(separator: ",")
    }

    /// The menu (or picker) a control opens, independent of the value it shows:
    /// "button||压缩、ZSTD（快且好）" and "button||压缩、无" are the same menu.
    static func menuKey(_ control: TourControl) -> String {
        // Pickers read "name、value"; anything else is its own control.
        let parts = control.key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let name = control.label.components(separatedBy: "、").first,
              name != control.label, !name.isEmpty else { return control.key }
        return "\(parts[0])|\(parts[1])|\(name)"
    }

    /// Tour order within a viewport: 0 the rest, 1 text fields (a keyboard that stays up covers
    /// the controls below its field), 2 deletes (they take the row's fields with them), 3 closes
    /// the page. A terminal's text view stays 0: its keys only show while it has the keyboard.
    static func rank(_ control: TourControl) -> Int {
        if control.type == .button, ["完成", "取消", "关闭", "Done", "Cancel", "Close"].contains(control.label) { return 3 }
        if [.textField, .secureTextField].contains(control.type) { return 1 }
        let id = control.key.split(separator: "|", omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        if ["删除", "移除", "清除", "Delete", "Remove", "Clear"].contains(control.label) || id.contains("remove") || id.contains("delete") { return 2 }
        return 0
    }

    /// Opens the menu `menu` (a `menuKey`) on the page and picks `option` in it.
    func applyMenu(_ menu: String, _ option: String) {
        for _ in 0..<8 {
            let screen = capture()
            if let opener = screen.controls.first(where: { $0.enabled && Self.menuKey($0) == menu }) {
                if opener.label.hasSuffix("、\(option)") {
                    menuState[menu] = option
                    return
                }
                let before = Set(screen.allControls.map(\.key))
                tapAt(opener)
                pause(0.9)
                let open = capture().allControls
                if let item = open.first(where: { $0.label == option && !before.contains($0.key) }) ?? open.first(where: { $0.label == option && $0.key != opener.key }) {
                    tapAt(item)
                    pause(1.0)
                    menuState[menu] = option
                } else {
                    note("  ! option \(option) of \(menu) not found")
                    neutralTap(capture())
                    pause(0.6)
                }
                return
            }
            guard scrollDown(screen) else { break }
            scrolls += 1
        }
        note("  ! menu \(menu) not found")
    }

    /// Back to the scroll position, and the menu choices the current pass works under.
    func reapplyPosition() {
        guard !passState.isEmpty else {
            reapplyScrolls()
            return
        }
        let target = scrolls
        scrolls = 0
        menuState = [:]
        for (menu, option) in passState.sorted(by: { $0.key < $1.key }) { applyMenu(menu, option) }
        while scrolls < target, scrollDown(capture()) { scrolls += 1 }
    }

    func neutralTap(_ screen: TourScreen) {
        let y = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.midY : screen.window.minY + 70
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.window.midX, dy: y)).tap()
    }

    func swipeSheetDown(_ screen: TourScreen) {
        let top = max(screen.frontNavFrame.minY, screen.window.minY + 60)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: screen.window.midX, dy: top + 8))
        let end = origin.withOffset(CGVector(dx: screen.window.midX, dy: screen.window.maxY - 40))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    func dismissKeyboard() {
        // Typing with nothing focused fails the whole test, so only act on a keyboard that is up.
        guard app.keyboards.firstMatch.exists else { return }
        let keys = app.keyboards.buttons
        for label in ["Return", "return", "完成", "Done", "前往", "Go", "搜索", "Search", "换行"] {
            let key = keys[label]
            if visible(key) {
                tapCenter(key)
                pause(0.5)
                if !app.keyboards.firstMatch.exists { return }
            }
        }
        if app.keyboards.firstMatch.exists, app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch.exists {
            app.typeText("\n")
            pause(0.5)
        }
        if app.keyboards.firstMatch.exists {
            // Interactive dismissal: drag the content down a little.
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let frame = app.frame
            origin.withOffset(CGVector(dx: frame.width * 0.25, dy: frame.height * 0.3))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: frame.width * 0.25, dy: frame.height * 0.6)), withVelocity: .default, thenHoldForDuration: 0.2)
            pause(0.5)
        }
    }

    // MARK: Snapshot

    func capture() -> TourScreen {
        var screen = TourScreen()
        guard let root = try? app.snapshot() else { return screen }
        screen.window = root.frame

        var navBars: [XCUIElementSnapshot] = []
        var chrome: [CGRect] = []
        var overlays: [CGRect] = []
        var searchBars: [CGRect] = []
        var leaves: [(XCUIElementSnapshot, Bool, Bool)] = []   // (element, inside alert, inside a navigation bar)
        var fingerprint: [String] = []

        func isControl(_ type: XCUIElement.ElementType) -> Bool {
            switch type {
            case .button, .switch, .toggle, .textField, .secureTextField, .textView, .searchField,
                 .slider, .stepper, .pickerWheel, .link, .menuItem, .menuButton, .popUpButton,
                 .tab, .disclosureTriangle, .segmentedControl, .cell, .incrementArrow, .decrementArrow:
                return true
            default:
                return false
            }
        }

        // Returns whether the subtree holds a control.
        @discardableResult
        func walk(_ node: XCUIElementSnapshot, inAlert: Bool, inKeyboard: Bool, inNav: Bool = false) -> Bool {
            let type = node.elementType
            if type == .keyboard {
                screen.hasKeyboard = true
                screen.keyboardTop = min(screen.keyboardTop, node.frame.minY)
                return false
            }
            if type == .navigationBar { navBars.append(node) }
            if type == .toolbar || type == .tabBar { chrome.append(node.frame) }
            if type == .searchField { searchBars.append(node.frame) }
            if ["wizard-back", "wizard-next", "wizard-create"].contains(node.identifier) { overlays.append(node.frame) }
            let alert = inAlert || type == .alert
            if type == .alert && screen.alertTitle.isEmpty {
                screen.alertTitle = node.label.isEmpty ? "alert" : node.label
            }
            var childHasControl = false
            for child in node.children {
                if walk(child, inAlert: alert, inKeyboard: inKeyboard, inNav: inNav || type == .navigationBar) { childHasControl = true }
            }
            if type == .staticText, !node.label.isEmpty, fingerprint.count < 80 {
                fingerprint.append("\(node.label)@\(Int(node.frame.minY))")
            }
            if isControl(type) {
                if !childHasControl { leaves.append((node, alert, inNav)) }
                return true
            }
            return childHasControl
        }
        walk(root, inAlert: false, inKeyboard: false)
        screen.fingerprint = fingerprint.joined(separator: "|")

        // Front navigation bar: the lowest one on screen (sheets sit below pushed pages).
        if let front = navBars.filter({ $0.frame.width > 0 && $0.frame.height > 0 }).max(by: { $0.frame.minY < $1.frame.minY }) {
            screen.frontNavFrame = front.frame
            screen.frontNavTitle = front.identifier
        }
        let top = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.maxY : screen.window.minY + 54
        var bottom = min(screen.window.maxY - 30, screen.keyboardTop)
        for rect in chrome where rect.minY > screen.window.midY { bottom = min(bottom, rect.minY) }
        let overlayTop = overlays.map(\.minY).min() ?? .infinity

        // Duplicate keys get an ordinal in reading order.
        let sorted = leaves.sorted { ($0.0.frame.minY, $0.0.frame.minX) < ($1.0.frame.minY, $1.0.frame.minX) }
        // The system edit menu over a focused field (paste, autofill, its page arrows) is not the app's.
        let editMenuItems: Set<String> = ["粘贴", "自动填充", "拷贝", "剪切", "全选", "选择", "前进", "返回",
                                          "Paste", "AutoFill", "Copy", "Cut", "Select All", "Select", "Forward", "Back"]
        let editMenu = screen.hasKeyboard && leaves.contains { ["粘贴", "自动填充", "Paste", "AutoFill"].contains($0.0.label) }
        var counts: [String: Int] = [:]
        let windowArea = screen.window.width * screen.window.height
        for (node, inAlert, inNav) in sorted {
            let frame = node.frame
            guard frame.width > 1, frame.height > 1, frame.intersects(screen.window) else { continue }
            if node.identifier == "BackButton" { continue }
            if frame.width * frame.height > windowArea * 0.5 { continue }
            let label = node.label.isEmpty ? (node.placeholderValue ?? node.title) : node.label
            if editMenu, node.elementType == .button, node.identifier.isEmpty, editMenuItems.contains(label) { continue }
            // Candidates of the system Chinese keyboard ("一, 一二三的一", and punctuation such as
            // "！" whose label is its identifier) are not the app's.
            if node.elementType == .cell, !node.identifier.isEmpty,
               label.hasPrefix(node.identifier + ", ") || (screen.hasKeyboard && label == node.identifier) { continue }
            // The system file picker and share sheet are not the app's: they are closed unexplored.
            if node.identifier.hasPrefix("DOC.") || ["shareCell", "actionGroupCell"].contains(node.identifier) { screen.documentPicker = true }
            let base = "\(Self.typeName(node.elementType))|\(node.identifier)|\(Self.keyLabel(label, identifier: node.identifier))"
            let ordinal = counts[base, default: 0]
            counts[base] = ordinal + 1
            let key = ordinal == 0 ? base : "\(base)#\(ordinal)"
            let slugSource = !node.identifier.isEmpty ? node.identifier : (label.isEmpty ? Self.typeName(node.elementType) : label)
            // A row partly under a floating search bar: a tap at its centre lands on the search
            // field, so it is tapped in the part clear of the bar, or not at all if too little shows.
            var tapFrame = frame
            var underSearch = false
            if node.elementType != .searchField {
                for bar in searchBars where bar.width > 0 && bar.insetBy(dx: 0, dy: 2).intersects(frame) && !bar.contains(frame) {
                    let below = CGRect(x: frame.minX, y: bar.maxY + 2, width: frame.width, height: frame.maxY - bar.maxY - 2)
                    let above = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: bar.minY - 2 - frame.minY)
                    let clear = below.height >= above.height ? below : above
                    if clear.height >= 24 { tapFrame = clear } else { underSearch = true }
                }
            }
            // A content row scrolled under the front navigation bar: a tap there lands on the bar,
            // so it is tapped in the part below it, or not at all (it is scrolled back into view).
            // Bar items may not sit inside the bar in the tree, so only wide rows count.
            let contentRow = !inNav && node.elementType != .searchField && frame.width > screen.window.width * 0.6
            var underNav = false
            if contentRow, !inAlert, screen.frontNavFrame.height > 0, tapFrame.minY < screen.frontNavFrame.maxY - 2,
               tapFrame.maxY > screen.frontNavFrame.minY {
                let below = CGRect(x: tapFrame.minX, y: screen.frontNavFrame.maxY + 2, width: tapFrame.width,
                                   height: tapFrame.maxY - screen.frontNavFrame.maxY - 2)
                if below.height >= 24 { tapFrame = below } else { underNav = true }
            }
            let control = TourControl(key: key, slug: Self.slug(slugSource) + (ordinal == 0 ? "" : "\(ordinal + 1)"),
                                      type: node.elementType, frame: tapFrame, enabled: node.isEnabled, label: label,
                                      underNav: underNav)
            if inAlert {
                if node.elementType == .button { screen.alertButtons.append(control) }
                continue
            }
            if node.elementType == .button, ["取消", "Cancel", "关闭", "Close"].contains(label) { screen.pickerCancel = control }
            screen.allControls.append(control)
            let inFrontNav = !contentRow && screen.frontNavFrame.height > 0 && screen.frontNavFrame.contains(CGPoint(x: frame.midX, y: frame.midY))
            let isOverlay = ["wizard-back", "wizard-next", "wizard-create"].contains(node.identifier)
            let fits = tapFrame.minY >= top - 2 && tapFrame.maxY <= bottom + 2 && (isOverlay || tapFrame.maxY <= overlayTop + 2)
            let tall = tapFrame.height > (bottom - top) * 0.8 && tapFrame.midY > top && tapFrame.midY < bottom
            if (inFrontNav || fits || tall) && !underSearch && !underNav {
                screen.controls.append(control)
            }
        }
        if screen.documentPicker {
            screen.controls = []
            screen.allControls = []
        }
        return screen
    }

    /// The label part of a control's key. Clock times (the demo data moves with the clock) and
    /// stepper values change while the tour runs and must not make the same control look new.
    static func keyLabel(_ label: String, identifier: String) -> String {
        var text = label.replacingOccurrences(of: #"\d{1,2}:\d{2}(:\d{2})?"#, with: "hh:mm", options: .regularExpression)
        if identifier == "backup-row", let mode = text.range(of: " · ", options: .backwards) {
            // The backup mode ("停机" / "模式未知") loads after the row appears.
            text = String(text[..<mode.lowerBound])
        }
        if ["Increment", "Decrement"].contains(where: { identifier == $0 || identifier.hasSuffix("-" + $0) }) {
            // A stepper's label carries its value: "核心、6, 增量" → "核心, 增量",
            // "迭代次数：11, 增量" → "迭代次数, 增量".
            text = text.replacingOccurrences(of: #"[、：:][^,]*,"#, with: ",", options: .regularExpression)
        }
        return text
    }

    /// The wizard step a page rests on, if it is a wizard page.
    static func wizardStep(_ marker: TourMarker) -> Int? {
        switch marker {
        case .step(let index): return index
        case .all(let markers): return markers.lazy.compactMap(wizardStep).first
        default: return nil
        }
    }

    static func typeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: return "button"
        case .switch: return "switch"
        case .toggle: return "toggle"
        case .textField: return "field"
        case .secureTextField: return "secure"
        case .textView: return "textview"
        case .searchField: return "search"
        case .slider: return "slider"
        case .stepper: return "stepper"
        case .pickerWheel: return "wheel"
        case .link: return "link"
        case .menuItem: return "menuitem"
        case .menuButton: return "menubutton"
        case .popUpButton: return "popup"
        case .tab: return "tab"
        case .cell: return "cell"
        case .segmentedControl: return "segmented"
        case .incrementArrow: return "inc"
        case .decrementArrow: return "dec"
        default: return "el\(type.rawValue)"
        }
    }

    static func slug(_ text: String) -> String {
        let cleaned = text.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        var result = String(cleaned).replacingOccurrences(of: "__", with: "_")
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return String(result.prefix(28)).isEmpty ? "x" : String(result.prefix(28))
    }

    // MARK: Taps

    func tapAt(_ control: TourControl) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var point = CGPoint(x: control.frame.midX, y: control.frame.midY)
        // SwiftUI toggles only flip when the switch itself is tapped.
        if control.type == .switch || control.type == .toggle {
            point.x = control.frame.maxX - 32
        }
        origin.withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// Scrolls the content back up by about a third of a screen.
    @discardableResult
    func scrollUp(_ screen: TourScreen) -> Bool {
        let top = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.maxY : screen.window.minY + 60
        let bottom = min(screen.window.maxY - 60, screen.keyboardTop - 10)
        let x = screen.window.minX + screen.window.width * 0.22
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: x, dy: top + (bottom - top) * 0.2))
        let to = origin.withOffset(CGVector(dx: x, dy: top + (bottom - top) * 0.55))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        pause(0.6)
        return capture().fingerprint != screen.fingerprint
    }

    /// Scrolls the content down by about half a screen. Returns false at the bottom.
    @discardableResult
    func scrollDown(_ screen: TourScreen) -> Bool {
        let top = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.maxY : screen.window.minY + 60
        let bottom = min(screen.window.maxY - 60, screen.keyboardTop - 10)
        let x = screen.window.minX + screen.window.width * 0.22
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: x, dy: bottom - (bottom - top) * 0.12))
        let to = origin.withOffset(CGVector(dx: x, dy: top + (bottom - top) * 0.38))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        pause(0.6)
        return capture().fingerprint != screen.fingerprint
    }

    /// Drags the content down by about `distance` points, to bring back rows under the top bar.
    func scrollUp(_ screen: TourScreen, by distance: CGFloat) {
        let top = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.maxY : screen.window.minY + 60
        let x = screen.window.minX + screen.window.width * 0.22
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: x, dy: top + 40))
        let to = origin.withOffset(CGVector(dx: x, dy: top + 40 + min(max(distance, 40), 300)))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        pause(0.6)
    }

    func reapplyScrolls() {
        guard scrolls > 0 else { return }
        for _ in 0..<scrolls { scrollDown(capture()) }
    }

    // MARK: Base screenshots (light)

    func baseShots(_ page: TourPage) {
        activity = "taking the base screenshots"
        shot("v0-base")
        var screen = capture()
        note("viewport 0: \(screen.controls.count) controls")
        for viewport in 1...10 {
            guard scrollDown(screen) else { break }
            screen = capture()
            shot("v\(viewport)-base")
        }
    }

    // MARK: Full tour (dark)

    func explore(_ page: TourPage) {
        var done = Set<String>()
        var disabled = Set<String>()
        var menus = Set<String>()       // menus already explored (by menuKey)
        var priority: [String] = []     // controls the last tap revealed: toured next
        var previousKeys: Set<String>?  // controls on screen before the last tap
        var tapped = 0
        var viewport = 0
        var passes: [[String: String]]?
        var pickerCloses = 0
        var keyboardDismissedAt = -1
        var navNudgedAt = -1        // viewport where rows under the navigation bar were scrolled back
        var passRounds = 0          // rounds of extra passes started
        var tappedAtPasses = 0      // `tapped` when the last round started
        seen = [:]
        recipes = [:]
        let budget = page.budget ?? pageBudget
        let deadline = min(Date().addingTimeInterval(budget), testEnd)
        shot("v0-base")
        pageLoop: while true {
            if Date() > deadline {
                note("  time budget of \(Int(budget))s reached")
                problems.append("\(page.name): time budget reached")
                break pageLoop
            }
            let screen = capture()
            // A page with a cap of 0 only runs its extras; its controls are toured elsewhere.
            for control in screen.controls where page.maxControls > 0 {
                if seen[control.key] == nil, !menuState.isEmpty { recipes[control.key] = menuState }
                seen[control.key] = control
                if !control.enabled { disabled.insert(control.key) }
            }
            if let before = previousKeys {
                // A tap that adds controls (a toggle, an added row) is followed through first:
                // a later tap on its neighbours can take them away again.
                let revealed = screen.controls.filter { !before.contains($0.key) }.map(\.key)
                priority = revealed + priority.filter { !revealed.contains($0) }
                previousKeys = nil
            }
            // A menu's opener shows the value picked last; its other values are the same menu.
            for control in screen.controls where !done.contains(control.key) && menus.contains(Self.menuKey(control)) {
                done.insert(control.key)
            }
            if screen.documentPicker {
                pickerCloses += 1
                note("  system sheet: closed unexplored")
                if pickerCloses > 3 { break pageLoop }
                if let cancel = screen.pickerCancel { tapAt(cancel) } else { swipeSheetDown(screen) }
                pause(1.2)
                continue
            }
            // Not-yet-tapped controls on screen that the viewport filter left out (for the log).
            let shown = Set(screen.controls.map(\.key))
            let leftBehind = screen.allControls
                .filter { !done.contains($0.key) && !shown.contains($0.key) && $0.frame.intersects(screen.window) }
                .prefix(4).map { "\($0.label)@\(Int($0.frame.minY))-\(Int($0.frame.maxY))" }.joined(separator: "; ")
            // Buttons that close the page come last, after scrolling, and buttons that delete
            // come after the rest of their viewport: either takes the other controls away.
            let open = screen.controls.filter { $0.enabled && !done.contains($0.key) }
                .enumerated().sorted { (Self.rank($0.element), $0.offset) < (Self.rank($1.element), $1.offset) }.map(\.element)
            if let first = open.first, Self.rank(first) == 3, viewport < 14, scrollDown(screen) {
                viewport += 1
                scrolls += 1
                shot("v\(viewport)-base")
                note("viewport \(viewport)")
                if !leftBehind.isEmpty { note("  left untapped above: \(leftBehind)") }
                continue
            }
            if let control = open.first(where: { priority.contains($0.key) && Self.rank($0) == 0 }) ?? open.first {
                done.insert(control.key)
                if tapped >= page.maxControls {
                    note("  cap of \(page.maxControls) controls reached")
                    break pageLoop
                }
                tapped += 1
                previousKeys = Set(screen.allControls.map(\.key))
                if handle(control, screen: screen, page: page, done: &done) { menus.insert(Self.menuKey(control)) }
                continue
            }
            // Rows the last scroll pushed under the navigation bar: scroll back a little to tap them
            // (only after scrolling, so a pull at the top cannot refresh the list or close a sheet).
            if viewport > 0, navNudgedAt != viewport, let hidden = screen.allControls.first(where: { $0.underNav && $0.enabled && !done.contains($0.key) }) {
                navNudgedAt = viewport
                note("  scrolling back for \(hidden.label) under the navigation bar")
                scrollUp(screen, by: screen.frontNavFrame.maxY - hidden.frame.minY + 24)
                continue
            }
            // A keyboard kept up (see `keyboardStays`) hides the rows under it and stops scrolling.
            if screen.hasKeyboard, viewport < 14, keyboardDismissedAt != viewport {
                keyboardDismissedAt = viewport
                dismissKeyboard()
                if !capture().hasKeyboard { continue }
            }
            if viewport < 14, scrollDown(screen) {
                viewport += 1
                scrolls += 1
                shot("v\(viewport)-base")
                note("viewport \(viewport)")
                if !leftBehind.isEmpty { note("  left untapped above: \(leftBehind)") }
                continue
            }
            // Controls seen but not tapped: a tap changed the page's state for good (a stepper, a
            // deleted row), or they only show under another menu choice. More passes from a fresh
            // start of the page, and one under each menu choice they were seen with.
            let missing = seen.keys.filter { !done.contains($0) && !disabled.contains($0) && !menus.contains(Self.menuKey(seen[$0]!)) }.sorted()
            // Another round of passes while the last one still tapped something new: a pass can
            // lose its viewport after a tap (a replayed restore), and a fresh start reaches the next rows.
            if passes?.isEmpty == true, tapped > tappedAtPasses, passRounds < 3 { passes = nil }
            if passes == nil {
                passRounds += 1
                tappedAtPasses = tapped
                var states: [[String: String]] = []
                if missing.contains(where: { recipes[$0] == nil }) { states.append([:]) }
                for key in missing {
                    if let state = recipes[key], !states.contains(state) { states.append(state) }
                }
                passes = Array(states.prefix(4))
            }
            guard !missing.isEmpty, Date() < deadline, let state = passes?.first else { break }
            passes?.removeFirst()
            note(state.isEmpty ? "second pass (fresh start)"
                : "pass under " + state.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: ", "))
            scrolls = 0
            viewport = 0
            keyboardDismissedAt = -1
            priority = []
            menuState = [:]
            passState = state
            guard reach(page) else {
                note("  ! could not reach the page again")
                break
            }
            for (menu, option) in state.sorted(by: { $0.key < $1.key }) { applyMenu(menu, option) }
            // Choices made on purpose are not explored again in this pass.
            for menu in state.keys { menus.insert(menu) }
        }
        passState = [:]
        if let extras = page.extras {
            if scrolls > 0 {
                // Extras work on the page at its top.
                scrolls = 0
                reach(page)
            }
            activity = "running the page extras"
            extras(self, page)
        }
        let skipped = seen.keys.filter { !done.contains($0) && !disabled.contains($0) && !menus.contains(Self.menuKey(seen[$0]!)) }.sorted()
        note("tapped \(tapped) controls; disabled: \(disabled.sorted().joined(separator: "; "))")
        if !skipped.isEmpty { note("NOT COVERED: \(skipped.joined(separator: "; "))") }
    }

    /// Taps the control, records what happened and restores the page. Returns whether it opened a
    /// picker (a menu that shows the chosen value on its opener).
    @discardableResult
    func handle(_ control: TourControl, screen before: TourScreen, page: TourPage, done: inout Set<String>) -> Bool {
        let started = Date()
        let beforeKeys = Set(before.allControls.map(\.key))
        activity = "handling \(control.key)"
        tapAt(control)
        pause(0.9)
        let after = capture()
        var outcome = "no change"
        var openedMenu = false

        if after.hasAlert {
            let buttons = after.alertButtons
            outcome = "alert \"\(after.alertTitle)\" [\(buttons.map(\.label).joined(separator: " | "))]"
            shot("\(control.slug)-alert")
            for (index, button) in buttons.enumerated() {
                if index > 0 {
                    restore(page)
                    guard let again = capture().controls.first(where: { $0.key == control.key }) else {
                        note("  ! could not reopen the alert for \(button.label)")
                        break
                    }
                    tapAt(again)
                    pause(0.9)
                    guard let fresh = capture().alertButtons.first(where: { $0.label == button.label }) else {
                        note("  ! alert did not reopen for \(button.label)")
                        break
                    }
                    tapAt(fresh)
                } else {
                    tapAt(button)
                }
                pause(1.0)
                shot("\(control.slug)-alert-\(Self.slug(button.label))")
            }
        } else if after.hasKeyboard && !before.hasKeyboard {
            outcome = "keyboard"
            shot("\(control.slug)-after")
            // Suggestions (e.g. tag chips) show only while the field is focused: tap them now,
            // focusing the field again before each.
            // Only right by the field: focusing it can also scroll other rows into view.
            let fieldY = after.controls.first(where: { $0.key == control.key })?.frame.midY ?? control.frame.midY
            let suggestions = after.controls.filter {
                // New with the focus, or already showing (a keyboard kept up earlier) but not tapped yet.
                (!beforeKeys.contains($0.key) || !done.contains($0.key)) && $0.key != control.key
                    && $0.enabled && $0.type == .button && Self.rank($0) == 0
                    && !$0.key.contains("Overflow") && !$0.label.contains("、") && abs($0.frame.midY - fieldY) < 160
            }
            if !suggestions.isEmpty {
                outcome = "keyboard, suggestions [\(suggestions.prefix(6).map(\.label).joined(separator: " | "))]"
                exploreMenu(control, items: Array(suggestions.prefix(6)), baseline: beforeKeys, isMenu: false, page: page, done: &done)
            }
        } else {
            shot("\(control.slug)-after")
            let navChanged = after.frontNavTitle != before.frontNavTitle || abs(after.frontNavFrame.minY - before.frontNavFrame.minY) > 4
            let fresh = after.allControls.filter { !beforeKeys.contains($0.key) && $0.enabled }
            let last = page.steps.last!.marker
            // A menu or picker list covers the bar: no title, new controls (not a page).
            // The wizard's step bar and buttons move to another step (each step is a page of its own).
            // (Not 添加 / 删除 of the wizard's disks and mount points: those change the step itself.)
            let stepBar = ["|wizard-step-", "|wizard-back|", "|wizard-next|", "|wizard-create|", "|wizard-advanced|", "|confirm-group-"]
                .contains { control.key.contains($0) }
            let menu = !stepBar && after.frontNavTitle.isEmpty && !fresh.isEmpty
            if stepBar {
                outcome = "wizard step changed"
            } else if menu {
                outcome = "menu [\(fresh.prefix(15).map(\.label).joined(separator: " | "))]"
                // A picker shows its value ("压缩、ZSTD（快且好）"): picking another one changes the page.
                openedMenu = fresh.contains { control.label.hasSuffix("、\($0.label)") }
                // Rows with the same menu (下载 / 复制链接 on every template): its options are toured once.
                let items = openedMenu ? fresh : fresh.filter { !done.contains($0.key) }
                if !items.isEmpty {
                    exploreMenu(control, items: Array(items.prefix(12)), baseline: beforeKeys, isMenu: openedMenu, page: page, done: &done)
                }
            } else if navChanged {
                outcome = "opened \"\(after.frontNavTitle)\""
            } else if !fresh.isEmpty && !isAt(last) && !stepBar {
                outcome = "popup [\(fresh.prefix(15).map(\.label).joined(separator: " | "))]"
                exploreMenu(control, items: Array(fresh.prefix(12)), baseline: beforeKeys, isMenu: false, page: page, done: &done)
            } else if !fresh.isEmpty {
                outcome = "revealed \(fresh.count) controls"
            } else if after.fingerprint != before.fingerprint {
                outcome = "changed"
            }
        }
        let how = restore(page)
        note(String(format: "%03d %@ → %@ · restore: %@ · %.1fs", shotIndex, control.key, outcome, how, Date().timeIntervalSince(started)))
        return openedMenu
    }

    /// Taps each item of a menu / picker that the control opened, reopening it in between.
    /// Controls that show up under an item (e.g. 版本 under 类型 Windows) are remembered with the
    /// choice, so a later pass can pick it again and tour them.
    func exploreMenu(_ control: TourControl, items: [TourControl], baseline: Set<String>, isMenu: Bool, page: TourPage, done: inout Set<String>) {
        let menu = Self.menuKey(control)
        for (index, item) in items.enumerated() {
            if index > 0 {
                restore(page)
                // The opener now shows the option just picked: find it by its menu, not its key.
                guard let opener = capture().controls.first(where: { $0.key == control.key })
                        ?? capture().controls.first(where: { $0.enabled && Self.menuKey($0) == menu }) else {
                    note("  ! menu opener \(control.key) gone")
                    return
                }
                tapAt(opener)
                pause(0.9)
            }
            guard let target = capture().allControls.first(where: { $0.key == item.key }) else {
                note("  ! menu item \(item.label) not found")
                continue
            }
            tapAt(target)
            pause(1.0)
            done.insert(item.key)
            note("  opt \(item.key)")
            shot("\(control.slug)-opt-\(item.slug)")
            guard isMenu, page.maxControls > 0 else { continue }
            menuState[menu] = item.label
            let now = capture().controls
            let nowKeys = Set(now.map(\.key))
            let gone = baseline.filter { !nowKeys.contains($0) }.compactMap { seen[$0] }
            for shown in now where !baseline.contains(shown.key) && seen[shown.key] == nil {
                // The same row relabelled by the choice (the disk scsi2 becoming ide0): already toured.
                if gone.contains(where: { $0.type == shown.type && abs($0.frame.midY - shown.frame.midY) < 4 && abs($0.frame.minX - shown.frame.minX) < 4 }) {
                    done.insert(shown.key)
                    continue
                }
                // The opener (or another picker of the page) now showing a different value.
                if shown.key != Self.menuKey(shown), seen.values.contains(where: { Self.menuKey($0) == Self.menuKey(shown) }) {
                    done.insert(shown.key)
                    continue
                }
                seen[shown.key] = shown
                recipes[shown.key] = menuState
            }
        }
    }

    /// The element's frame, or nil when it is gone or has no size. Reads a snapshot, which can
    /// fail without failing the test (reading `frame` of an element that just disappeared fails it).
    func frameOf(_ target: XCUIElement) -> CGRect? {
        guard target.exists, let snapshot = try? target.snapshot() else { return nil }
        let frame = snapshot.frame
        return frame.width > 1 && frame.height > 1 ? frame : nil
    }

    /// Whether the element is on screen, without XCTest's hittability check (`isHittable` fails
    /// the test when an element has no valid activation point, e.g. while it animates).
    func visible(_ target: XCUIElement) -> Bool {
        guard let frame = frameOf(target) else { return false }
        return app.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    func screenPoint(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Taps the centre of the element's frame (no hittability check, see `visible`).
    func tapCenter(_ target: XCUIElement) {
        guard let frame = frameOf(target) else { return }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    // MARK: Helpers for steps and extras

    func tapID(_ identifier: String) {
        tapElement(element(identifier))
    }

    /// Taps an element and waits for `marker`, tapping again (up to three times) when the tap got
    /// lost, e.g. on a row that moved while its list was still loading or refreshing.
    func tapID(_ identifier: String, until marker: TourMarker) {
        for _ in 0..<3 {
            let target = element(identifier)
            // Scrolls to it first: rows of a lazy list below the fold are not in the tree yet.
            if bringIntoView(target) {
                waitUntilStill(target)
                // A button that waits on loaded data (e.g. permissions) ignores taps until enabled.
                let enabled = NSPredicate(format: "isEnabled == true")
                _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: target)], timeout: 8)
                tapCenter(target)
            }
            if waitFor(marker, timeout: 8) { return }
        }
    }

    func tapButton(_ label: String) {
        tapElement(app.buttons[label].firstMatch)
    }

    /// Taps an item of an open menu where it is (scrolling would close the menu).
    func tapMenuItem(_ label: String) {
        let item = app.buttons[label].firstMatch
        if item.waitForExistence(timeout: 4) { tapCenter(item) }
    }

    /// Taps an element, scrolling to it first if needed (never fails the test).
    func tapElement(_ target: XCUIElement) {
        if bringIntoView(target) { tapCenter(target) }
    }

    /// Scrolls until the element's centre is clear of the navigation bar, the bottom bars and the
    /// keyboard, so a tap at its centre lands on it and not on a bar it scrolled under. Elements of
    /// the bars themselves don't move when scrolling and count as clear. Returns false if it never
    /// shows up.
    @discardableResult
    func bringIntoView(_ target: XCUIElement) -> Bool {
        if !target.waitForExistence(timeout: 6) {
            for _ in 0..<6 where !target.exists {
                scrollDown(capture())
            }
        }
        guard target.exists else { return false }
        for _ in 0..<7 {
            let screen = capture()
            guard let frame = frameOf(target) else { return false }
            let top = screen.frontNavFrame.height > 0 ? screen.frontNavFrame.maxY + 4 : screen.window.minY + 100
            let bottom = min(screen.window.maxY - 100, screen.keyboardTop - 4)
            let inside = frame.midX > screen.window.minX && frame.midX < screen.window.maxX
            if inside && frame.midY >= top && frame.midY <= bottom { return true }
            if frame.midY < top { scrollUp(screen) } else { scrollDown(screen) }
            guard let moved = frameOf(target) else { return false }
            if abs(moved.midY - frame.midY) < 1 { return visible(target) }
        }
        return false
    }

    func typeInto(id identifier: String, _ text: String) {
        let field = element(identifier)
        guard bringIntoView(field) else { return }
        tapCenter(field)
        field.typeText(text)
    }

    /// Long-presses the first element with this identifier, screenshots the menu, taps each
    /// destructive-looking item to show its alert, then cancels.
    func longPressMenu(_ identifier: String, page: TourPage, items: [String]) {
        for item in [""] + items {
            let target = element(identifier)
            guard bringIntoView(target) else { note("  ! extras: no \(identifier)"); return }
            guard let frame = frameOf(target) else { note("  ! extras: no \(identifier)"); return }
            screenPoint(frame.midX, frame.midY).press(forDuration: 1.2)
            pause(1.0)
            if item.isEmpty {
                shot("\(Self.slug(identifier))-longpress")
                note("extras: long press \(identifier)")
                restore(page)
                continue
            }
            let button = app.buttons[item].firstMatch
            if button.waitForExistence(timeout: 3) && visible(button) {
                tapCenter(button)
                pause(1.0)
                shot("\(Self.slug(identifier))-menu-\(Self.slug(item))")
                note("extras: long press \(identifier) → \(item)")
            } else {
                note("  ! extras: menu item \(item) missing")
            }
            restore(page)
        }
    }

    /// Swipes the first element with this identifier to the left and taps each action.
    func swipeActions(_ identifier: String, page: TourPage, items: [String]) {
        for item in [""] + items {
            let target = element(identifier)
            guard bringIntoView(target) else { note("  ! extras: no \(identifier)"); return }
            guard let frame = frameOf(target) else { note("  ! extras: no \(identifier)"); return }
            screenPoint(frame.maxX - 30, frame.midY).press(forDuration: 0.05, thenDragTo: screenPoint(frame.minX + 40, frame.midY))
            pause(0.8)
            if item.isEmpty {
                shot("\(Self.slug(identifier))-swipe")
                note("extras: swipe \(identifier)")
                restore(page)
                if capture().allControls.contains(where: { items.contains($0.label) }) { neutralTap(capture()) }
                continue
            }
            let button = app.buttons[item].firstMatch
            if button.waitForExistence(timeout: 3) && visible(button) {
                tapCenter(button)
                pause(1.0)
                shot("\(Self.slug(identifier))-swipe-\(Self.slug(item))")
                note("extras: swipe \(identifier) → \(item)")
            } else {
                note("  ! extras: swipe action \(item) missing")
            }
            restore(page)
        }
    }
}

// MARK: - Pages

enum TourPages {
    static func step(_ label: String, _ marker: TourMarker, _ action: @escaping (TourTestCase) -> Void) -> TourStep {
        TourStep(label: label, marker: marker, action: action)
    }

    // Common paths.
    static let home = step("home", .id("home-title")) { _ in }
    static let overview = step("overview", .id("node-pve")) { $0.tapButton("总览") }
    static func node(_ name: String) -> TourStep { step("node \(name)", .all([.id("node-charts"), .nav(name)])) { $0.tapID("node-\(name)") } }
    static func guest(_ vmid: Int) -> TourStep { step("guest \(vmid)", .id("guest-charts")) { $0.tapID("guest-\(vmid)") } }
    static let settings = step("settings", .id("settings-auto-refresh")) { $0.tapID("home-settings") }
    // The firewall row is the last one and can sit below the fold (unloaded), so go by the title.
    static let datacenter = step("datacenter", .nav("数据中心")) { $0.tapID("home-datacenter") }

    static func page(_ name: String, _ steps: [TourStep], max: Int = 100, budget: TimeInterval? = nil,
                     extras: ((TourTestCase, TourPage) -> Void)? = nil) -> TourPage {
        TourPage(name: name, steps: steps, maxControls: max, budget: budget, extras: extras)
    }

    static let homeAndSettings: [TourPage] = [
        page("home", [home]),
        page("settings", [home, settings]),
        page("server-settings", [home, settings, step("server", .id("server-fingerprint")) { $0.tapID("settings-server-Homelab") }]),
        page("server-edit", [home, settings, step("server", .id("server-fingerprint")) { $0.tapID("settings-server-Homelab") },
                             step("edit", .nav("编辑服务器")) { $0.tapID("server-edit") }]),
        page("add-server", [home, step("add", .nav("添加服务器")) { $0.tapID("home-add-server") }]),
        page("about", [home, settings, step("about", .nav("关于")) { $0.tapID("settings-about") }]),
        page("widget-gallery", [home, settings, step("gallery", .id("widget-gallery")) { $0.tapID("settings-widget-gallery") }]),
    ]

    static let datacenterAndTasks: [TourPage] = [
        page("datacenter", [home, datacenter]),
        page("dc-firewall", [home, datacenter, step("firewall", .id("firewall-enable")) { $0.tapID("datacenter-firewall") }]),
        page("server-tasks", [home, step("tasks", .id("task-row")) { $0.tapButton("任务") }]),
        page("task-log", [home, step("tasks", .id("task-row")) { $0.tapButton("任务") },
                          step("log", .nav("任务日志")) { $0.tapID("task-row", until: .nav("任务日志")) }]),
    ]

    static let overviewAndNodes: [TourPage] = [
        page("overview", [home, overview], max: 100),
        page("node-pve", [home, overview, node("pve")]),
        page("node-pve2", [home, overview, node("pve2")]),
        page("node-charts", [home, overview, node("pve"), step("charts", .id("chart-cpu")) { $0.tapID("node-charts") }]),
        page("node-tasks", [home, overview, node("pve"), step("tasks", .id("task-row")) { $0.tapID("node-tasks") }]),
    ]

    static let nodeTools: [TourPage] = [
        page("syslog", [home, overview, node("pve"), step("syslog", .id("syslog-list")) { $0.tapID("node-syslog") }]),
        page("updates", [home, overview, node("pve"), step("updates", .id("apt-package")) { $0.tapID("node-updates") }]),
        page("node-firewall", [home, overview, node("pve"), step("firewall", .id("firewall-enable")) { $0.tapButton("防火墙") }]),
        page("node-shell", [home, overview, node("pve"), step("shell", .gone("node-charts")) { $0.tapButton("Shell") }], max: 60),
    ]

    static let guestVM: [TourPage] = [
        page("guest-100", [home, overview, guest(100)], max: 120, budget: 900),
        page("guest-100-charts", [home, overview, guest(100), step("charts", .id("chart-cpu")) { $0.tapID("guest-charts") }]),
        page("guest-100-hardware", [home, overview, guest(100), step("hardware", .id("hardware-processor")) { $0.tapID("guest-hardware") }]),
        page("guest-100-cloudinit", [home, overview, guest(100), step("cloudinit", .id("cloudinit-user")) { $0.tapID("guest-cloudinit") }]),
        page("guest-100-config", [home, overview, guest(100), step("config", .nav("配置")) { $0.tapButton("配置") }]),
        page("guest-100-snapshots", [home, overview, guest(100), step("snapshots", .nav("快照")) { $0.tapButton("快照") }]) { tour, page in
            tour.swipeActions("snapshot-row", page: page, items: ["回滚", "删除"])
            tour.longPressMenu("snapshot-row", page: page, items: ["回滚到此快照", "删除快照"])
        },
        page("guest-100-firewall", [home, overview, guest(100), step("firewall", .id("firewall-enable")) { $0.tapButton("防火墙") }]),
        page("guest-100-tasks", [home, overview, guest(100), step("tasks", .gone("guest-charts")) { $0.tapButton("任务历史") }]),
    ]

    static let guestSheets: [TourPage] = [
        page("backup-now", [home, overview, guest(100), step("backup now", .id("backup-start")) { $0.tapID("backup-now", until: .id("backup-start")) }], budget: 900),
        page("restore", [home, overview, guest(100), step("restore", .id("restore-start")) { $0.tapID("backup-row", until: .id("restore-start")) }]),
        page("backups-menu", [home, overview, guest(100)], max: 0) { tour, page in
            tour.longPressMenu("backup-row", page: page, items: ["恢复…", "删除备份"])
        },
        page("clone", [home, overview, guest(100), step("clone", .id("clone-start")) { $0.tapID("guest-clone") }]),
        page("migrate", [home, overview, guest(100), step("migrate", .id("migrate-start")) { $0.tapID("guest-migrate") }]),
        page("destroy", [home, overview, guest(201), step("destroy", .id("destroy-confirmation")) { $0.tapID("guest-destroy") }]),
        page("notes-edit", [home, overview, guest(100), step("notes", .id("notes-editor")) { $0.tapID("notes-edit", until: .id("notes-editor")) }]),
        page("hardware-cpu", [home, overview, guest(100), step("hardware", .id("hardware-processor")) { $0.tapID("guest-hardware") },
                              step("cpu", .nav("处理器")) { $0.tapID("hardware-processor") }]),
        page("hardware-memory", [home, overview, guest(100), step("hardware", .id("hardware-processor")) { $0.tapID("guest-hardware") },
                                 step("memory", .nav("内存")) { $0.tapID("hardware-memory") }]),
        page("snapshot-create", [home, overview, guest(100), step("snapshots", .nav("快照")) { $0.tapButton("快照") },
                                 step("create", .nav("创建快照")) { $0.tapButton("创建快照") }]),
    ]

    static let otherGuests: [TourPage] = [
        page("guest-101", [home, overview, guest(101)], max: 90),
        page("guest-200", [home, overview, guest(200)], max: 90),
        page("guest-201", [home, overview, guest(201)], max: 90),
        page("guest-9000", [home, overview, guest(9000)], max: 90),
        page("guest-9001", [home, overview, guest(9001)], max: 90),
        page("guest-200-hardware", [home, overview, guest(200), step("resources", .nav("资源")) { $0.tapID("guest-hardware") }]),
        page("vnc-100", [home, overview, guest(100), step("vnc", .gone("guest-charts")) { $0.tapButton("图形控制台（VNC）") }], max: 80),
        page("console-200", [home, overview, guest(200), step("console", .gone("guest-charts")) { $0.tapButton("控制台") }], max: 80),
    ]

    static let storage: [TourPage] = [
        page("storage-local", [home, overview, step("local", .id("storage-download-url")) { $0.tapID("storage-local") }]),
        page("storage-local-zfs", [home, overview, step("local-zfs", .nav("local-zfs")) { $0.tapID("storage-local-zfs") }]),
        page("upload", [home, overview, step("local", .id("storage-download-url")) { $0.tapID("storage-local") },
                        step("upload", .id("upload-pick")) { $0.tapID("storage-upload") }]),
        page("download-url", [home, overview, step("local", .id("storage-download-url")) { $0.tapID("storage-local") },
                              step("download", .id("download-url-field")) { $0.tapID("storage-download-url") }]),
        page("templates", [home, overview, step("local", .id("storage-download-url")) { $0.tapID("storage-local") },
                           step("templates", .id("template-row")) { $0.tapID("storage-templates") }], max: 30, budget: 1200) { tour, page in
            tour.longPressMenu("template-row", page: page, items: [])
        },
    ]

    // Wizards. `advanced` taps the 高级 toggle on the first step (it stays on for every step).
    static func vmWizard(_ index: Int, advanced: Bool) -> TourPage {
        var steps = [home, overview,
                     step("open", .all([.id("wizard-form"), .step(0)])) { tour in
                         tour.tapID("overview-menu")
                         tour.pause(0.8)
                         tour.tapMenuItem("新建虚拟机")
                     }]
        if advanced {
            steps.append(step("advanced", .all([.id("wizard-form"), .step(0)])) { $0.tapID("wizard-advanced") })
        }
        for target in stride(from: 1, through: index, by: 1) {
            steps.append(step("step \(target)", .step(target)) { tour in
                if target == 2 {
                    // OS step needs a choice to continue.
                    let noMedia = tour.app.buttons["不使用任何介质"].firstMatch
                    if tour.visible(noMedia) { tour.tapCenter(noMedia) }
                }
                tour.tapID("wizard-next")
            })
        }
        return page("vm-wizard-\(index)\(advanced ? "-adv" : "")", steps)
    }

    static func ctWizard(_ index: Int, advanced: Bool) -> TourPage {
        var steps = [home, overview,
                     step("open", .all([.id("wizard-form"), .step(0)])) { tour in
                         tour.tapID("overview-menu")
                         tour.pause(0.8)
                         tour.tapMenuItem("新建容器")
                     }]
        if advanced {
            steps.append(step("advanced", .all([.id("wizard-form"), .step(0)])) { $0.tapID("wizard-advanced") })
        }
        for target in stride(from: 1, through: index, by: 1) {
            steps.append(step("step \(target)", .step(target)) { tour in
                if target == 1 {
                    // Confirm first: with the keyboard up the list can unload the row below the
                    // focused one, while the row above it stays.
                    tour.typeInto(id: "ct-password-confirm", "demo-password")
                    tour.typeInto(id: "ct-password", "demo-password")
                    if tour.app.keyboards.firstMatch.exists { tour.dismissKeyboard() }
                }
                if target == 2 {
                    let picker = tour.app.descendants(matching: .any)["ct-template"].firstMatch
                    if picker.waitForExistence(timeout: 8) {
                        tour.tapCenter(picker)
                        let item = tour.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'debian-13-standard'")).firstMatch
                        if item.waitForExistence(timeout: 5) { tour.tapCenter(item) }
                        tour.pause(0.6)
                    }
                }
                tour.tapID("wizard-next")
            })
        }
        return page("ct-wizard-\(index)\(advanced ? "-adv" : "")", steps)
    }

    // Datacenter → 备份作业: list, detail, the new and edit forms with each sub-page, the guests
    // without a job and the schedule simulator.
    static let backupJobsStep = step("backup jobs", .id("backup-job-backup-nightly")) {
        $0.tapID("datacenter-backup", until: .id("backup-job-backup-nightly"))
    }
    // By its title (the job's comment): the 「现在运行」 row at the top drops out of the tree once
    // the page is scrolled down, and the tour would take the page for lost.
    static let backupJobDetail = step("job detail", .nav("每晚备份在跑的服务")) {
        $0.tapID("backup-job-backup-nightly", until: .nav("每晚备份在跑的服务"))
    }
    static let backupJobEdit = step("edit job", .nav("编辑备份作业")) { $0.tapID("backup-job-edit", until: .nav("编辑备份作业")) }
    static let backupJobNew = step("new job", .nav("新增备份作业")) { $0.tapID("backup-job-add", until: .nav("新增备份作业")) }

    static func jobSubpage(_ id: String, _ title: String) -> TourStep {
        step(title, .nav(title)) { $0.tapID(id, until: .nav(title)) }
    }

    static let backupJobs: [TourPage] = [
        page("backup-jobs", [home, datacenter, backupJobsStep]),
        page("backup-job-detail", [home, datacenter, backupJobsStep, backupJobDetail], budget: 900),
        page("backup-job-new", [home, datacenter, backupJobsStep, backupJobNew], budget: 1500),
        page("backup-job-edit", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit], budget: 1500),
        page("backup-job-guests", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-guests", "要包括的客户机")]),
        page("backup-job-notification", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-notification", "通知")]),
        page("backup-job-retention", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-retention", "保留")]),
        page("backup-job-notes", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-notes", "备注模板")]),
        page("backup-job-advanced", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-advanced", "高级")]),
        page("backup-job-new-advanced", [home, datacenter, backupJobsStep, backupJobNew, jobSubpage("job-advanced", "高级")]),
        page("backup-job-edit-simulator", [home, datacenter, backupJobsStep, backupJobDetail, backupJobEdit, jobSubpage("job-simulator", "调度模拟器")]),
        page("backup-uncovered", [home, datacenter, backupJobsStep, jobSubpage("backup-uncovered", "没有备份作业的客户机")]),
        page("backup-simulator", [home, datacenter, backupJobsStep, jobSubpage("backup-simulator", "调度模拟器")]),
    ]

    static let all: [TourPage] = homeAndSettings + datacenterAndTasks + overviewAndNodes + nodeTools + guestVM
        + guestSheets + otherGuests + storage + backupJobs
        + (0..<8).map { vmWizard($0, advanced: true) } + (0..<8).map { ctWizard($0, advanced: true) }

    /// Light: every page plus the wizard steps without 高级.
    static let lightExtra: [TourPage] = (0..<8).map { vmWizard($0, advanced: false) } + (0..<8).map { ctWizard($0, advanced: false) }

    /// Pages numbered in `all` order (light-only pages continue the numbering).
    static func numbered(_ pages: [TourPage]) -> [(Int, TourPage)] {
        let everything = all + lightExtra
        return pages.map { page in (everything.firstIndex { $0.name == page.name } ?? 99, page) }
    }
}

// MARK: - Test classes (dark: full tour; light: base shots)
//
// Each test method runs a few pages and must end well inside its time allowance (a test that hits
// the allowance fails, and every page after the cut goes unvisited). The CI shards in
// scripts/ci-plan.py group whole classes; the not-covered report there is per shard.

private func slice(_ pages: [TourPage], _ range: Range<Int>) -> [(Int, TourPage)] {
    TourPages.numbered(Array(pages[range.clamped(to: 0..<pages.count)]))
}

final class TourHomeSettings: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1HomeSettings() { runTour(TourPages.numbered(TourPages.homeAndSettings)) }
    func test2DatacenterTasks() { runTour(TourPages.numbered(TourPages.datacenterAndTasks)) }
}

final class TourOverviewNodes: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1Overview() { runTour(slice(TourPages.overviewAndNodes, 0..<3)) }
    func test2NodesTools() { runTour(slice(TourPages.overviewAndNodes, 3..<99) + TourPages.numbered(TourPages.nodeTools)) }
}

final class TourGuestVM: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1Guest100() { runTour(slice(TourPages.guestVM, 0..<1)) }
    func test2GuestPages() { runTour(slice(TourPages.guestVM, 1..<99)) }
}

final class TourGuestSheets: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1() { runTour(slice(TourPages.guestSheets, 0..<5)) }
    func test2() { runTour(slice(TourPages.guestSheets, 5..<99)) }
}

final class TourOtherGuests: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1() { runTour(slice(TourPages.otherGuests, 0..<2)) }
    func test2() { runTour(slice(TourPages.otherGuests, 2..<4)) }
    func test3() { runTour(slice(TourPages.otherGuests, 4..<6)) }
    func test4() { runTour(slice(TourPages.otherGuests, 6..<99)) }
}

final class TourStorage: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1() { runTour(slice(TourPages.storage, 0..<2)) }
    func test2() { runTour(slice(TourPages.storage, 2..<99)) }
}

final class TourBackupJobs: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    func test1ListDetail() { runTour(slice(TourPages.backupJobs, 0..<2)) }
    func test2New() { runTour(slice(TourPages.backupJobs, 2..<3)) }
    func test3Edit() { runTour(slice(TourPages.backupJobs, 3..<4)) }
    func test4SubPages() { runTour(slice(TourPages.backupJobs, 4..<99)) }
}

final class TourVMWizard: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    // Every step is a long form (each picker, field and alert is tried): more time per page, two
    // pages per test, and the tests spread over two CI shards (scripts/ci-plan.py).
    override func setUp() {
        super.setUp()
        pageBudget = 900
    }
    private var pages: [TourPage] { (0..<8).map { TourPages.vmWizard($0, advanced: true) } }
    func test1Steps0to1() { runTour(slice(pages, 0..<2)) }
    func test2Steps2to3() { runTour(slice(pages, 2..<4)) }
    func test3Steps4to5() { runTour(slice(pages, 4..<6)) }
    func test4Steps6to7() { runTour(slice(pages, 6..<8)) }
}

final class TourCTWizard: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .dark }
    // Every step is a long form (each picker, field and alert is tried): more time per page, two
    // pages per test, and the tests spread over two CI shards (scripts/ci-plan.py).
    override func setUp() {
        super.setUp()
        pageBudget = 900
    }
    private var pages: [TourPage] { (0..<8).map { TourPages.ctWizard($0, advanced: true) } }
    func test1Steps0to1() { runTour(slice(pages, 0..<2)) }
    func test2Steps2to3() { runTour(slice(pages, 2..<4)) }
    func test3Steps4to5() { runTour(slice(pages, 4..<6)) }
    func test4Steps6to7() { runTour(slice(pages, 6..<8)) }
}

final class TourLightPages: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .light }
    private var pages: [TourPage] {
        TourPages.homeAndSettings + TourPages.datacenterAndTasks + TourPages.overviewAndNodes + TourPages.nodeTools
            + TourPages.guestVM + TourPages.guestSheets + TourPages.otherGuests + TourPages.storage
    }
    func test1() { runTour(slice(pages, 0..<23)) }
    func test2() { runTour(slice(pages, 23..<99)) }
    func test3BackupJobs() { runTour(TourPages.numbered(TourPages.backupJobs)) }
}

final class TourLightWizards: TourTestCase {
    override var appearance: XCUIDevice.Appearance { .light }
    // Four tests of 8 pages: a stalled accessibility query on the hosted simulator stops a test,
    // and then only the rest of that quarter is lost (listed as a page problem).
    func test1VMAdvanced() { runTour(TourPages.numbered((0..<8).map { TourPages.vmWizard($0, advanced: true) })) }
    func test2CTAdvanced() { runTour(TourPages.numbered((0..<8).map { TourPages.ctWizard($0, advanced: true) })) }
    func test3VMBasic() { runTour(TourPages.numbered((0..<8).map { TourPages.vmWizard($0, advanced: false) })) }
    func test4CTBasic() { runTour(TourPages.numbered((0..<8).map { TourPages.ctWizard($0, advanced: false) })) }
}
