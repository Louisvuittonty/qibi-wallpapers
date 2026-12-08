import XCTest

/// Real app UI only: no fixtures, credentials or glass-pixel assertions.
/// The pinned-rail case requires public SFW cards to verify actual feed motion.
/// Add this file to an iOS UI-testing target whose Target Application is Qibi.
/// Run serially on a clean simulator; the persistence case intentionally shares app defaults.
@MainActor
final class HomeNavigationUITests: XCTestCase {
    private enum Expansion: String {
        case expanded = "已展开", collapsed = "已收起"
        var opposite: Self { self == .expanded ? .collapsed : .expanded }
    }
    private enum UIStateError: Error { case unavailable }
    private let sorts = ["random", "latest", "popular", "toplist", "favorites", "views"]
    private let tabLabels = ["首页", "发现", "收藏", "设置"]
    private let defaultWaitTimeout: TimeInterval = 30
    private let hittableWaitTimeout: TimeInterval = 60
    private var diagnosticApp: XCUIApplication?

    func testPurityToggleChangesOnlySecondRowWithoutOpeningSortMenu() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer { restoreExpansion(original, in: app); app.terminate() }
        let selectedBefore = selectedSorts(in: app)

        // Exercise both directions, regardless of the persisted initial value.
        for expected in [original.opposite, original] {
            try tap(button("home.togglePurity", in: app))
            try expectExpansion(expected, in: app)
            XCTAssertEqual(selectedSorts(in: app), selectedBefore,
                           "The arrow must not change the first-row sort selection.")
            XCTAssertFalse(button("home.sortOptions", in: app).exists,
                           "The obsolete sorting Menu must be removed.")
            let obsoleteMenu = app.descendants(matching: .any).matching(
                NSPredicate(format: "label IN %@", ["显示顺序", "升序", "降序", "改为升序", "改为降序"])
            ).firstMatch
            XCTAssertFalse(obsoleteMenu.exists, "Toggling the second row must not open a sort menu.")
            XCTAssertFalse(button("home.topRange.1w", in: app).exists)
            try requireHittable(button("navigation.search", in: app))
        }
    }

    func testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer {
            if button("filters.cancel", in: app).exists {
                button("filters.cancel", in: app).tap()
            }
            restoreExpansion(original, in: app)
            app.terminate()
        }
        if original == .collapsed {
            try tap(button("home.togglePurity", in: app))
            try expectExpansion(.expanded, in: app)
        }
        try tap(button("home.filters", in: app))

        let rail = app.scrollViews["filters.ratio"]
        try requireHittable(rail)
        let options = ["any", "landscape", "portrait"].map {
            button("filters.ratio.\($0)", in: app)
        }
        for option in options { try requireExists(option) }
        let selectedBefore = options.first(where: \.isSelected)?.identifier
        let custom = app.staticTexts["filters.ratio.custom"]
        let customBefore = custom.exists ? custom.label : nil
        XCTAssertTrue(selectedBefore != nil || customBefore != nil,
                      "The stored ratio must have a shortcut or advanced-ratio description.")

        rail.swipeLeft()
        rail.swipeRight()
        guard let changedDraft = options.first(where: { !$0.isSelected }) else {
            XCTFail("A different draft direction must be available.")
            throw UIStateError.unavailable
        }
        try tap(changedDraft)
        try tap(button("filters.cancel", in: app))
        try tap(button("home.filters", in: app))
        let reopened = ["any", "landscape", "portrait"].map {
            button("filters.ratio.\($0)", in: app)
        }
        XCTAssertEqual(reopened.first(where: \.isSelected)?.identifier, selectedBefore,
                       "Horizontal navigation and cancel must not apply the draft.")
        let reopenedCustom = app.staticTexts["filters.ratio.custom"]
        XCTAssertEqual(reopenedCustom.exists ? reopenedCustom.label : nil, customBefore)
    }

    func testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer { restoreExpansion(original, in: app); app.terminate() }
        if original == .collapsed {
            try tap(button("home.togglePurity", in: app))
            try expectExpansion(.expanded, in: app)
        }

        let feed = app.scrollViews["home.wallpaperScroll"]
        let sortRail = app.scrollViews["home.sortMenu"]
        let purityRail = app.scrollViews["home.purityMenu"]
        let arrow = button("home.togglePurity", in: app)
        try requireHittable(feed)
        try requireHittable(sortRail)
        try requireHittable(purityRail)
        try requireHittable(arrow)

        let cards = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper.")
        )
        guard wait("Public SFW wallpaper cards must load before scroll verification", {
            cards.count > 0
        }, timeout: 30) else { throw UIStateError.unavailable }
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "home-before-scroll-glass-rails"
        before.lifetime = .keepAlways
        add(before)
        let headerY = sortRail.frame.minY
        let cardID = cards.firstMatch.identifier
        let card = app.buttons.matching(identifier: cardID).firstMatch
        let cardY = card.frame.minY
        let start = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.76))
        let end = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.61))
        start.press(forDuration: 0.05, thenDragTo: end)

        try requireHittable(sortRail)
        try requireHittable(purityRail)
        try requireHittable(arrow)
        XCTAssertEqual(sortRail.frame.minY, headerY, accuracy: 12,
                       "The glass controls should remain pinned while the feed scrolls.")
        XCTAssertLessThan(card.frame.minY, cardY,
                          "The real wallpaper grid must continue moving under the pinned controls.")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "home-scrolled-glass-rails"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testHorizontalMenuHasSixEntriesAndSelectsFavoritesAndViews() throws {
        let app = try launchHome()
        defer { app.terminate() }
        let strip = try sortStrip(in: app)
        strip.swipeRight()
        strip.swipeRight()

        // These are real horizontal gestures in the strip, never vertical feed swipes.
        for sort in sorts {
            _ = try revealSort(sort, in: app, strip: strip)
        }
        for (sort, title) in [("favorites", "收藏最多"), ("views", "浏览最多")] {
            let chip = try revealSort(sort, in: app, strip: strip)
            try tap(chip)
            guard wait("\(sort) must expose the selected accessibility trait", {
                chip.isSelected
            }) else { throw UIStateError.unavailable }
            let label = chip.label
            XCTAssertTrue(label.contains(title), "Unexpected label: \(label)")
        }

        // The existing ranking entry still opens its real time-range menu.
        try tap(try revealSort("toplist", in: app, strip: strip))
        let week = button("home.topRange.1w", in: app)
        try tap(week)
        try requireHittable(button("home.togglePurity", in: app))
    }

    func testDockSwitchesBetweenAllFourRootDestinations() throws {
        let app = try launchHome()
        defer { app.terminate() }
        try requireHittable(app.scrollViews["navigation.menuRail"])
        for index in [1, 2, 3, 0] {
            try selectTab(index, in: app)
            switch index {
            case 1:
                try requireExists(app.descendants(matching: .any)
                    .matching(identifier: "discover.section.space").firstMatch)
            case 2:
                try requireExists(app.descendants(matching: .any)
                    .matching(identifier: "favorites.screen").firstMatch)
            case 3:
                try requireExists(app.descendants(matching: .any)
                    .matching(identifier: "settings.appearance").firstMatch)
            default:
                try requireHittable(button("home.togglePurity", in: app))
            }
            try requireHittable(button("navigation.search", in: app))
        }
    }

    func testSearchSheetOpensAndClosesFromEveryDockDestination() throws {
        let app = try launchHome()
        defer { app.terminate() }
        for index in 0...3 {
            try selectTab(index, in: app)
            try tap(button("navigation.search", in: app))
            let field = app.textFields.matching(identifier: "search.field").firstMatch
            try requireHittable(field)
            let searchBar = app.navigationBars["搜索"]
            try requireExists(searchBar)
            // WallpaperSearchView's confirmation toolbar currently has no ID.
            // Scope its public Chinese title to the search navigation bar instead.
            try tap(searchBar.buttons["完成"])
            guard wait("Search sheet must dismiss without changing the selected tab", {
                !field.exists && self.button("navigation.tab.\(index)", in: app).isSelected
                    && self.button("navigation.search", in: app).isHittable
            }) else { throw UIStateError.unavailable }
        }
    }

    func testPurityExpansionPersistsAcrossRelaunchAndRestoresOriginalValue() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer { restoreExpansion(original, in: app); app.terminate() }

        // Do not pass a home.showsPurity launch override: this must test AppStorage.
        try tap(button("home.togglePurity", in: app))
        try expectExpansion(original.opposite, in: app)
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        XCTAssertEqual(try expansion(in: app), original.opposite,
                       "home.showsPurity must survive process termination and launch.")
        try expectExpansion(original.opposite, in: app)
        // The defer restores and verifies the exact original value, even after a failure.
    }

    private func launchHome() throws -> XCUIApplication {
        let app = XCUIApplication()
        diagnosticApp = app
        // Real public SFW preference only; no test mode, mock feed, API key or preview flags.
        // Never override home.showsPurity, including on the second launch.
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_CN",
                               "-discover.purity", "sfw"]
        app.launch()
        try requireHittable(button("home.togglePurity", in: app))
        return app
    }

    private func button(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: identifier).firstMatch
    }

    private func selectedSorts(in app: XCUIApplication) -> [String] {
        sorts.filter {
            let chip = button("home.sort.\($0)", in: app)
            return chip.exists && chip.isSelected
        }
    }

    private func expansion(in app: XCUIApplication) throws -> Expansion {
        let toggle = button("home.togglePurity", in: app)
        // launchHome already checks the arrow's hittability; reading its
        // state needs only a value query, not another existence/hit-test pair.
        var observed: Expansion?
        guard wait("Toggle must expose 已展开 or 已收起 as its accessibilityValue", {
            observed = (toggle.value as? String).flatMap(Expansion.init(rawValue:))
            return observed != nil
        }), let state = observed else {
            throw UIStateError.unavailable
        }
        return state
    }

    private func expectExpansion(_ expected: Expansion, in app: XCUIApplication) throws {
        let toggle = button("home.togglePurity", in: app)
        let safe = button("home.purity.sfw", in: app)
        let filters = button("home.filters", in: app)
        guard wait("Toggle value must match \(expected.rawValue)", {
            toggle.value as? String == expected.rawValue
        }) else { throw UIStateError.unavailable }
        if expected == .expanded {
            try requireHittable(safe)
            try requireHittable(filters)
            XCTAssertTrue(safe.isSelected, "Acceptance stays on the public SFW UI preference.")
        } else {
            guard wait("Collapsed SFW chip must be absent", { !safe.exists }),
                  wait("Collapsed filter button must be absent", { !filters.exists }) else {
                throw UIStateError.unavailable
            }
        }
    }

    private func restoreExpansion(_ original: Expansion, in app: XCUIApplication) {
        do {
            if app.state != .runningForeground { app.launch() }
            if try expansion(in: app) != original {
                try tap(button("home.togglePurity", in: app))
            }
            try expectExpansion(original, in: app)
        } catch {
            XCTFail("Could not restore the original home.showsPurity UI state.")
        }
    }

    private func selectTab(_ index: Int, in app: XCUIApplication) throws {
        try tap(button("navigation.tab.\(index)", in: app))
        guard wait("Dock must select \(tabLabels[index])", {
            let tab = self.button("navigation.tab.\(index)", in: app)
            return tab.exists && tab.isHittable && tab.isSelected
        }) else { throw UIStateError.unavailable }
        XCTAssertEqual(button("navigation.tab.\(index)", in: app).label, tabLabels[index])
    }

    private func sortStrip(in app: XCUIApplication) throws -> XCUIElement {
        let strip = app.scrollViews.matching(identifier: "home.sortMenu").firstMatch
        try requireHittable(strip)
        return strip
    }

    private func revealSort(_ sort: String, in app: XCUIApplication,
                            strip: XCUIElement) throws -> XCUIElement {
        let chip = button("home.sort.\(sort)", in: app)
        for _ in 0..<4 {
            if chip.exists && chip.isHittable { return chip }
            strip.swipeLeft()
        }
        for _ in 0..<4 {
            if chip.exists && chip.isHittable { return chip }
            strip.swipeRight()
        }
        try requireHittable(chip)
        return chip
    }

    private func tap(_ element: XCUIElement) throws {
        try requireHittable(element)
        element.tap()
    }

    private func requireExists(_ element: XCUIElement) throws {
        guard wait("Required UI element must become accessible (existence phase)", {
            element.exists
        }) else { throw UIStateError.unavailable }
    }

    private func requireHittable(_ element: XCUIElement) throws {
        // AX existence can take 3–6s on the Intel runner. Give each remote
        // property its own budget; existence is not evidence of hittability.
        try requireExists(element)
        guard wait("Required UI element must become hittable (hittability phase)", {
            element.isHittable
        }, timeout: hittableWaitTimeout) else { throw UIStateError.unavailable }
    }

    @discardableResult
    private func wait(_ message: String, _ condition: () -> Bool,
                      timeout: TimeInterval? = nil,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let budget = timeout ?? defaultWaitTimeout
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + budget
        // Do not wrap AX calls in an outer XCTWaiter: its deadline can cancel
        // an in-flight remote query (code 1001) rather than return a UI result.
        // A query already in flight may finish after this polling budget;
        // XCTest's own remote-query timeout still applies to that query.
        while true {
            if condition() { return true }
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        attachFailureDiagnostics("\(message)\nBudget: \(budget)s; elapsed: \(elapsed)s")
        XCTFail("\(message) (budget \(budget)s; elapsed \(elapsed)s; remote query may have timed out)",
                file: file, line: line)
        return false
    }

    private func attachFailureDiagnostics(_ message: String) {
        // Outside any expired waiter, and screen-based so background/exit
        // failures also retain what the simulator actually displayed.
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "home-ui-wait-failure"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        var details = message
        if let app = diagnosticApp {
            let state = app.state
            details += "\nApplication state: \(state)"
            if state == .runningForeground {
                details += "\n\(app.debugDescription)"
            } else {
                details += "\nAX debugDescription unavailable while app is not foreground; no activation attempted."
            }
        }
        let hierarchy = XCTAttachment(string: details)
        hierarchy.name = "home-ui-wait-failure-debugDescription"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
}
