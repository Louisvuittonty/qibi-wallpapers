import XCTest

/// Real app UI only: no fixtures, credentials or glass-pixel assertions.
/// The pinned-rail case requires public SFW cards to verify actual feed motion.
/// Run serially on a clean iOS 26 iPhone simulator for both native drag regressions.
/// The test target launches Qibi; the persistence case intentionally uses real app defaults.
@MainActor
final class HomeNavigationUITests: XCTestCase {
    private enum Expansion: String {
        case expanded = "已展开", collapsed = "已收起"
        var opposite: Self { self == .expanded ? .collapsed : .expanded }
    }
    private enum UIStateError: Error { case unavailable }
    private let sortTitles = ["随机", "最新", "热门", "排行榜", "收藏最多", "浏览最多"]
    private let directionTitles = ["全部", "横向", "纵向"]
    private let tabLabels = ["首页", "发现", "收藏", "设置"]
    private let defaultWaitTimeout: TimeInterval = 30
    private let hittableWaitTimeout: TimeInterval = 60
    private var diagnosticApp: XCUIApplication?

    func testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed() throws {
        let app = try launchHome()
        defer { app.terminate() }
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper.")
        ).firstMatch
        try tap(card, named: "public SFW wallpaper card")

        let back = button("detail.back", in: app)
        let info = button("detail.info", in: app)
        try requireHittable(back, named: "preview back control")
        try requireExists(identified("detail.metadata", in: app), named: "resolution and file size")
        try requireHittable(info, named: "wallpaper info")
        try requireHittable(identified("detail.more", in: app), named: "wallpaper more menu")
        try requireHittable(button("detail.save", in: app), named: "original download control")
        try requireHittable(button("detail.favorite", in: app), named: "local favorite control")
        let homeTab = tab(0, in: app)
        XCTAssertFalse(homeTab.exists && homeTab.isHittable,
                       "The wallpaper preview must not have a usable root dock.")
        try requireHittable(button("detail.zoom", in: app), named: "loaded wallpaper framing control")
        attachScreenshot("detail-immersive-wallpaper", in: app)

        try tap(info, named: "wallpaper info")
        let infoBar = app.navigationBars["壁纸信息"]
        try requireExists(infoBar, named: "wallpaper information panel")
        attachScreenshot("detail-information-panel", in: app)
        try tap(infoBar.buttons["完成"], named: "close wallpaper information")
        try tap(back, named: "return from wallpaper preview")
        try requireRoot(0, in: app)
        try requireSelected(tab(0, in: app), named: "restored home dock tab")
    }

    func testPurityToggleChangesOnlySecondRowWithoutOpeningSortMenu() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer { restoreExpansion(original, in: app); app.terminate() }
        let sortControl = try requireSegmentedControl("home.sort.segments", in: app)
        let selectedBefore = try selectedSort(in: sortControl)

        // Exercise both directions, regardless of the persisted initial value.
        for expected in [original.opposite, original] {
            try tap(button("home.togglePurity", in: app))
            try expectExpansion(expected, in: app)
            XCTAssertEqual(try selectedSort(in: sortControl), selectedBefore,
                           "The arrow must not change the first-row sort selection.")
            XCTAssertFalse(identified("home.sortOptions", in: app).exists,
                           "The obsolete sorting Menu must be removed.")
            let obsoleteMenu = app.descendants(matching: .any).matching(
                NSPredicate(format: "label IN %@", ["显示顺序", "升序", "降序", "改为升序", "改为降序"])
            ).firstMatch
            XCTAssertFalse(obsoleteMenu.exists, "Toggling the second row must not open a sort menu.")
            XCTAssertFalse(identified("home.topRange.1w", in: app).exists)
            try requireHittable(searchButton(in: app), named: "bottom search entry")
            if expected == .expanded { try verifyLockedPurityRequiresAuthorization(in: app) }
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

        let rail = try requireScrollRail("filters.ratio", in: app)
        let control = try requireSegmentedControl("filters.ratio.segments", in: app)
        let options = try directionOptions(in: control)
        let custom = identified("filters.ratio.custom", in: app)
        var initialSelection: [String] = []
        var customBefore: String?
        guard wait("The stored ratio must expose one selected segment or a custom-ratio description", {
            initialSelection = self.selectedTitles(in: options)
            customBefore = custom.exists ? custom.label : nil
            return (initialSelection.count == 1 && customBefore == nil)
                || (initialSelection.isEmpty && customBefore != nil)
        }) else { throw UIStateError.unavailable }

        rail.swipeLeft()
        rail.swipeRight()
        guard let changedDraft = options.first(where: { !initialSelection.contains($0.title) }) else {
            XCTFail("A different draft direction must be available.")
            throw UIStateError.unavailable
        }
        try tap(try reveal(changedDraft.element, in: rail, named: changedDraft.title),
                named: "direction \(changedDraft.title)")
        guard wait("The draft must switch to \(changedDraft.title) before cancellation", {
            self.selectedTitles(in: options) == [changedDraft.title] && !custom.exists
        }) else { throw UIStateError.unavailable }

        let cancel = button("filters.cancel", in: app)
        try tap(cancel, named: "cancel filter draft")
        guard wait("Cancel must close the filter sheet", { !cancel.exists }) else {
            throw UIStateError.unavailable
        }
        try tap(button("home.filters", in: app))
        let reopened = try directionOptions(in: requireSegmentedControl("filters.ratio.segments", in: app))
        guard wait("Reopening after cancel must restore the stored ratio, not the draft", {
            self.selectedTitles(in: reopened) == initialSelection && (custom.exists ? custom.label : nil) == customBefore
        }) else { throw UIStateError.unavailable }
    }

    func testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls() throws {
        let app = try launchHome()
        let original = try expansion(in: app)
        defer { restoreExpansion(original, in: app); app.terminate() }
        if original == .collapsed {
            try tap(button("home.togglePurity", in: app))
            try expectExpansion(.expanded, in: app)
        }

        let feed = try requireScrollRail("home.wallpaperScroll", in: app)
        let sortRail = try requireScrollRail("home.sortMenu", in: app)
        let purityRail = try requireScrollRail("home.purityMenu", in: app)
        let arrow = button("home.togglePurity", in: app)
        try requireHittable(arrow, named: "home.togglePurity")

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
        let strip = try requireScrollRail("home.sortMenu", in: app)
        let control = try requireSegmentedControl("home.sort.segments", in: app)
        strip.swipeRight()
        strip.swipeRight()

        // Visit all six real AX segments using the horizontal strip, never the vertical feed.
        for title in sortTitles {
            _ = try reveal(segment(title, in: control), in: strip, named: "sort \(title)")
        }
        for title in ["收藏最多", "浏览最多"] {
            let option = try reveal(segment(title, in: control), in: strip, named: "sort \(title)")
            try tap(option, named: "sort \(title)")
            try requireSelected(option, named: "sort \(title)")
        }

        let rangeMenu = identified("home.topRangeMenu", in: app)
        XCTAssertFalse(rangeMenu.exists, "The range menu belongs only to the ranking sort.")
        let ranking = try reveal(segment("排行榜", in: control), in: strip, named: "sort 排行榜")
        try tap(ranking, named: "sort 排行榜")
        try requireSelected(ranking, named: "sort 排行榜")
        XCTAssertFalse(identified("home.topRange.1w", in: app).exists,
                       "Selecting the ranking segment must not itself open the range menu.")
        try tap(rangeMenu, named: "separate ranking range menu home.topRangeMenu")
        let week = identified("home.topRange.1w", in: app)
        try tap(week, named: "ranking range home.topRange.1w")
        guard wait("Choosing a ranking period must close the menu and leave 排行榜 selected", {
            !week.exists && ranking.exists && ranking.isSelected
        }) else { throw UIStateError.unavailable }
        try requireHittable(button("home.togglePurity", in: app))
    }

    func testNativeSortLensDragsToAdjacentSegment() throws {
        let app = try launchHome()
        defer { app.terminate() }
        let strip = try requireScrollRail("home.sortMenu", in: app)
        let control = try requireSegmentedControl("home.sort.segments", in: app)
        let source = try selectLeadingSortForDrag(in: control, strip: strip)
        let destination = segment("最新", in: control)
        try requireHittable(source, named: "selected sort 随机")
        try requireHittable(destination, named: "adjacent sort 最新")
        let points = try horizontalDragPoints(from: source, to: destination, within: strip)
        try requireDragStart(source, destination, named: "随机 → 最新")

        attachScreenshot("home-sort-drag-before", in: app)
        defer { attachScreenshot("home-sort-drag-after", in: app) }
        dragLens(from: points.start, to: points.end)
        try requireDragSelectionChanged(from: source, to: destination, named: "随机 → 最新")
    }

    func testNativeTabLensDragsToAdjacentDestination() throws {
        let app = try launchHome()
        defer { app.terminate() }
        // This case specifically tests the iOS 26 native bar: no legacy AX fallback.
        let source = nativeTab(0, in: app)
        let destination = nativeTab(1, in: app)
        try requireHittable(source, named: "native 首页 tab")
        try requireHittable(destination, named: "native 发现 tab")
        let points = try horizontalDragPoints(from: source, to: destination)
        try requireDragStart(source, destination, named: "首页 → 发现")

        attachScreenshot("navigation-drag-before", in: app)
        defer { attachScreenshot("navigation-drag-after", in: app) }
        dragLens(from: points.start, to: points.end)
        try requireDragSelectionChanged(from: source, to: destination, named: "首页 → 发现")
        try requireRoot(1, in: app)
    }

    func testDockSwitchesBetweenAllFourRootDestinations() throws {
        let app = try launchHome()
        defer { app.terminate() }
        if #unavailable(iOS 26.0) {
            try requireHittable(app.scrollViews["navigation.menuRail"], named: "legacy dock rail")
        }
        for index in [1, 2, 3, 0] {
            try selectTab(index, in: app)
            try requireRoot(index, in: app)
            try requireHittable(searchButton(in: app), named: "bottom search entry")
        }
    }

    func testSearchSheetOpensAndClosesFromEveryDockDestination() throws {
        let app = try launchHome()
        defer { app.terminate() }
        for index in 0...3 {
            try selectTab(index, in: app)
            let search = searchButton(in: app)
            try tap(search, named: "bottom search entry")
            let field = app.textFields.matching(identifier: "search.field").firstMatch
            try requireHittable(field, named: "search field search.field")
            let searchBar = app.navigationBars["搜索"]
            try requireExists(searchBar, named: "搜索 navigation bar")
            // WallpaperSearchView's confirmation toolbar currently has no ID.
            // Scope its public Chinese title to the search navigation bar instead.
            try tap(searchBar.buttons["完成"], named: "search confirmation 完成")
            let originalTab = tab(index, in: app)
            guard wait("Search must dismiss and restore the \(tabLabels[index]) tab", {
                !field.exists && originalTab.exists && originalTab.isSelected
            }) else { throw UIStateError.unavailable }
            try requireRoot(index, in: app)
            try requireHittable(search, named: "bottom search entry after dismissal")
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

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    private func requireSegmentedControl(_ identifier: String, in app: XCUIApplication) throws -> XCUIElement {
        let native = app.segmentedControls.matching(identifier: identifier).firstMatch
        // SwiftUI can put the identifier on an AX container around the native picker.
        let control = native.exists ? native : identified(identifier, in: app)
        try requireExists(control, named: "segmented control \(identifier)")
        return control
    }

    private func segment(_ title: String, in control: XCUIElement, adorned: Bool = false) -> XCUIElement {
        let label = adorned
            ? NSPredicate(format: "label CONTAINS %@ OR identifier == %@", title, title)
            : NSPredicate(format: "label == %@ OR identifier == %@", title, title)
        let button = control.buttons.matching(label).firstMatch
        return button.exists ? button : control.descendants(matching: .any).matching(label).firstMatch
    }

    private func selectedSort(in control: XCUIElement) throws -> String {
        let selected = control.descendants(matching: .any).matching(
            NSPredicate(format: "selected == YES AND label IN %@", sortTitles)
        )
        guard wait("Exactly one of the six sort segments must expose the selected AX trait", {
            selected.count == 1
        }) else { throw UIStateError.unavailable }
        return selected.firstMatch.label
    }

    private func directionOptions(in control: XCUIElement) throws -> [(title: String, element: XCUIElement)] {
        try directionTitles.map { title in
            let option = segment(title, in: control)
            try requireExists(option, named: "direction segment \(title)")
            return (title: title, element: option)
        }
    }

    private func selectedTitles(in options: [(title: String, element: XCUIElement)]) -> [String] {
        options.filter { $0.element.isSelected }.map { $0.title }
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
        let filters = button("home.filters", in: app)
        guard wait("Toggle value must match \(expected.rawValue)", {
            toggle.value as? String == expected.rawValue
        }) else { throw UIStateError.unavailable }
        if expected == .expanded {
            let control = try requireSegmentedControl("home.purity.segments", in: app)
            let safe = segment("安全", in: control, adorned: true)
            try requireHittable(safe, named: "安全 purity segment")
            try requireHittable(filters, named: "home.filters")
            try requireSelected(safe, named: "public SFW purity segment 安全")
        } else {
            let purity = identified("home.purity.segments", in: app)
            guard wait("Collapsed purity control must be absent", { !purity.exists }),
                  wait("Collapsed filter button must be absent", { !filters.exists }) else {
                throw UIStateError.unavailable
            }
        }
    }

    private func verifyLockedPurityRequiresAuthorization(in app: XCUIApplication) throws {
        // The CI simulator is clean, so a locked choice must route to settings,
        // never select restricted content. Do not enter or save a key.
        let rail = try requireScrollRail("home.purityMenu", in: app)
        let control = try requireSegmentedControl("home.purity.segments", in: app)
        let sensitive = segment("敏感", in: control, adorned: true)
        try requireExists(segment("成人", in: control, adorned: true), named: "成人 purity segment")
        let done = app.navigationBars["API key 与内容"].buttons["完成"]
        var dismissed = false
        defer {
            // Dismiss the sheet on failures too, so the enclosing test can restore expansion.
            if !dismissed && done.exists && done.isHittable { done.tap() }
        }
        try tap(try reveal(sensitive, in: rail, named: "locked purity segment 敏感"),
                named: "locked purity segment 敏感")
        let keyField = app.secureTextFields.matching(identifier: "apiKey.input").firstMatch
        try requireExists(keyField, named: "authorization key field apiKey.input")
        let validate = button("apiKey.validate", in: app)
        try requireExists(validate, named: "key validation button apiKey.validate")
        XCTAssertFalse(validate.isEnabled, "A clean simulator must have no saved key to validate.")
        try tap(done, named: "close authorization settings")
        guard wait("Authorization sheet must close without unlocking 敏感", {
            !keyField.exists && sensitive.exists && !sensitive.isSelected
        }) else { throw UIStateError.unavailable }
        dismissed = true
        try expectExpansion(.expanded, in: app)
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

    private func nativeTab(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "label == %@", tabLabels[index])).firstMatch
    }

    private func tab(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        if #available(iOS 26.0, *) { return nativeTab(index, in: app) }
        return button("navigation.tab.\(index)", in: app)
    }

    private func searchButton(in app: XCUIApplication) -> XCUIElement {
        if #available(iOS 26.0, *) {
            // Tab(role: .search) can use the simulator's system locale rather than the app's.
            let native = app.tabBars.buttons.matching(
                NSPredicate(format: "label IN %@ OR identifier == %@", ["搜索", "搜索壁纸", "Search"], "navigation.search")
            ).firstMatch
            if native.exists { return native }
        }
        // The native search role can also expose a separate sibling button with this ID.
        return button("navigation.search", in: app)
    }

    private func selectTab(_ index: Int, in app: XCUIApplication) throws {
        let destination = tab(index, in: app)
        try tap(destination, named: "dock tab \(tabLabels[index])")
        try requireSelected(destination, named: "dock tab \(tabLabels[index])")
        XCTAssertEqual(destination.label, tabLabels[index])
    }

    private func requireRoot(_ index: Int, in app: XCUIApplication) throws {
        switch index {
        case 1:
            try requireExists(identified("discover.section.space", in: app), named: "发现 root section")
        case 2:
            try requireExists(identified("favorites.screen", in: app), named: "收藏 root screen")
        case 3:
            try requireExists(identified("settings.appearance", in: app), named: "设置 root appearance section")
        default:
            try requireHittable(button("home.togglePurity", in: app), named: "首页 root purity toggle")
        }
    }

    private func requireScrollRail(_ identifier: String, in app: XCUIApplication) throws -> XCUIElement {
        let scrollView = app.scrollViews.matching(identifier: identifier).firstMatch
        let rail = scrollView.exists ? scrollView : identified(identifier, in: app)
        try requireHittable(rail, named: "scroll rail \(identifier)")
        return rail
    }

    private func reveal(_ option: XCUIElement, in strip: XCUIElement, named name: String,
                        towardTrailingFirst: Bool = true) throws -> XCUIElement {
        for trailing in [towardTrailingFirst, !towardTrailingFirst] {
            for _ in 0..<4 {
                if option.exists && option.isHittable { return option }
                if trailing { strip.swipeLeft() } else { strip.swipeRight() }
            }
        }
        try requireHittable(option, named: name)
        return option
    }

    private func selectLeadingSortForDrag(in control: XCUIElement, strip: XCUIElement) throws -> XCUIElement {
        let source = try reveal(segment("随机", in: control), in: strip, named: "sort 随机",
                                towardTrailingFirst: false)
        // Setup only: normalize persisted sorting so both neighboring segments
        // fit simultaneously. No tap is used to select 最新 in the drag case.
        if !source.isSelected { try tap(source, named: "drag setup 随机") }
        try requireSelected(source, named: "drag setup 随机")
        return source
    }

    private func horizontalDragPoints(from source: XCUIElement, to destination: XCUIElement,
                                      within rail: XCUIElement? = nil) throws -> (start: XCUICoordinate, end: XCUICoordinate) {
        let first = source.frame
        let second = destination.frame
        let startCenter = CGPoint(x: first.midX, y: first.midY)
        let endCenter = CGPoint(x: second.midX, y: second.midY)
        let railFrame = rail?.frame
        guard !first.isEmpty, !second.isEmpty, first.midX < second.midX,
              abs(first.midY - second.midY) < min(first.height, second.height) / 2,
              railFrame.map({ $0.contains(startCenter) && $0.contains(endCenter) }) ?? true else {
            let message = "Drag requires two leading-to-trailing AX centers on one visible row. "
                + "Source: \(first); destination: \(second); rail: \(String(describing: railFrame))"
            attachFailureDiagnostics(message)
            XCTFail(message)
            throw UIStateError.unavailable
        }
        let center = CGVector(dx: 0.5, dy: 0.5)
        return (source.coordinate(withNormalizedOffset: center), destination.coordinate(withNormalizedOffset: center))
    }

    private func requireDragStart(_ source: XCUIElement, _ destination: XCUIElement, named name: String) throws {
        guard wait("Drag \(name) must start with only the source selected", {
            source.exists && destination.exists && source.isSelected && !destination.isSelected
        }) else { throw UIStateError.unavailable }
    }

    private func dragLens(from start: XCUICoordinate, to end: XCUICoordinate) {
        // One uninterrupted hold, slow horizontal move and release; no endpoint tap.
        start.press(forDuration: 0.45, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.20)
    }

    private func requireDragSelectionChanged(from source: XCUIElement, to destination: XCUIElement,
                                             named name: String) throws {
        guard wait("After releasing drag \(name), destination must be selected and source deselected", {
            source.exists && destination.exists && !source.isSelected && destination.isSelected
        }) else { throw UIStateError.unavailable }
    }

    private func attachScreenshot(_ name: String, in app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func tap(_ element: XCUIElement, named name: String = "required UI element") throws {
        try requireHittable(element, named: name)
        element.tap()
    }

    private func requireExists(_ element: XCUIElement, named name: String = "required UI element") throws {
        guard wait("\(name) must become accessible (existence phase)", {
            element.exists
        }) else { throw UIStateError.unavailable }
    }

    private func requireHittable(_ element: XCUIElement, named name: String = "required UI element") throws {
        // AX existence can take 3–6s on the Intel runner. Give each remote
        // property its own budget; existence is not evidence of hittability.
        try requireExists(element, named: name)
        guard wait("\(name) must become hittable (hittability phase)", {
            element.isHittable
        }, timeout: hittableWaitTimeout) else { throw UIStateError.unavailable }
    }

    private func requireSelected(_ element: XCUIElement, named name: String) throws {
        guard wait("\(name) must expose the selected accessibility trait", {
            element.exists && element.isSelected
        }) else { throw UIStateError.unavailable }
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
