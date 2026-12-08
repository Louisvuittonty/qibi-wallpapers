import XCTest

/// App UI on a clean iOS 26 iPhone. No fixtures, keys, preview flags or material/pixel assertions.
@MainActor
final class HomeNavigationUITests: XCTestCase {
    private enum MissingUI: Error { case contract }
    private let sorts = ["random", "latest", "popular", "toplist", "favorites", "views"]
    private let directions = ["全部", "横向", "纵向"]
    private let tabs = ["首页", "发现", "收藏", "设置"]

    func testHomeSortRailAndRankingRange() throws {
        let app = launch()
        let rail = app.scrollViews["home.sortMenu"].firstMatch
        try ready(rail, "horizontal sort scroll view")
        let random = sort("random", in: app)
        try reveal(random, on: rail, towardTrailing: false)
        attach("home-sort-rail-leading", in: app)
        for key in sorts.dropFirst() { try reveal(sort(key, in: app), on: rail) }
        for key in ["favorites", "views"] {
            let option = sort(key, in: app)
            try reveal(option, on: rail)
            option.tap()
            try selected(option, "sort \(key)")
        }
        attach("home-sort-rail-trailing", in: app)
        let opener = id("home.topRangeMenu", in: app)
        let week = id("home.topRange.1w", in: app)
        XCTAssertFalse(week.exists, "Ranking periods must not be offered in the views sort.")
        let ranking = sort("toplist", in: app)
        try reveal(ranking, on: rail, towardTrailing: false)
        ranking.tap()
        try selected(ranking, "ranking sort")
        XCTAssertFalse(week.exists, "Selecting ranking must not also open the period menu.")
        // An active ranking pill can expose the same action under the menu identifier.
        try tap(opener.isHittable ? opener : ranking, "active ranking period menu")
        try ready(week, "ranking period 最近1周")
        attach("home-toplist-range-menu", in: app)
        week.tap()
        try expect("The menu closes and ranking stays selected") { !week.exists && ranking.isSelected }
    }

    func testHomePurityToggleAndPersistence() throws {
        let app = launch()
        let toggle = app.buttons["home.togglePurity"].firstMatch
        let rail = app.scrollViews["home.sortMenu"].firstMatch
        let random = sort("random", in: app)
        try ready(rail, "sort rail")
        try reveal(random, on: rail, towardTrailing: false)
        if !random.isSelected { random.tap() }
        try selected(random, "initial sort")
        try ready(toggle, "purity arrow")
        let original = try expansion(of: toggle)
        toggle.tap()
        try checkPurity(!original, in: app)
        try selected(random, "sort after toggling purity")
        XCTAssertFalse(id("home.topRange.1w", in: app).exists)
        app.terminate()
        app.launch()
        try checkPurity(!original, in: app)
        try tap(toggle, "restore original purity expansion")
        try checkPurity(original, in: app)
    }

    func testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue() throws {
        let app = launch()
        try expandPurity(in: app)
        let filters = app.buttons["home.filters"].firstMatch
        try tap(filters, "home filters")
        let rail = id("filters.ratio", in: app)
        try ready(rail, "direction rail")
        let native = app.segmentedControls["filters.ratio.segments"].firstMatch
        let control = native.exists ? native : id("filters.ratio.segments", in: app)
        try visible(control, "direction segmented control")
        let options = directions.map { control.buttons[$0].firstMatch }
        for (index, option) in options.enumerated() { try visible(option, "direction \(directions[index])") }
        let custom = id("filters.ratio.custom", in: app)
        func picked() -> [Int] { options.indices.filter { options[$0].isSelected } }
        let stored = picked()
        let customBefore = custom.exists ? custom.label : nil
        XCTAssertTrue(stored.count == 1 ? customBefore == nil : stored.isEmpty && customBefore != nil,
                      "A stored direction or custom ratio must be exposed")
        guard let draft = options.first(where: { !$0.isSelected }) else {
            XCTFail("A different draft direction must be available")
            throw MissingUI.contract
        }
        try reveal(draft, on: rail)
        draft.tap()
        try selected(draft, "changed draft direction")
        attach("home-filters-direction", in: app)
        let cancel = app.buttons["filters.cancel"].firstMatch
        try tap(cancel, "cancel filters")
        try expect("Cancel closes the filter sheet") { !cancel.exists }
        try tap(filters, "reopen home filters")
        try visible(control, "restored direction control")
        XCTAssertEqual(picked(), stored, "Cancel must not persist the changed direction")
        XCTAssertEqual(custom.exists ? custom.label : nil, customBefore)
    }

    func testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls() throws {
        let app = launch()
        try expandPurity(in: app)
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let sortRail = app.scrollViews["home.sortMenu"].firstMatch
        let purityRail = app.scrollViews["home.purityMenu"].firstMatch
        try ready(feed, "wallpaper feed")
        try ready(sortRail, "pinned sort rail")
        try ready(purityRail, "pinned purity rail")
        let first = wallpapers(in: app).firstMatch
        try visible(first, "public SFW wallpaper", timeout: 30)
        let card = app.buttons[first.identifier].firstMatch
        let beforeY = card.frame.midY
        let headerY = sortRail.frame.minY
        attach("home-before-scroll-glass-rails", in: app)
        feed.swipeUp(velocity: .slow)
        try ready(sortRail, "sort rail after scrolling")
        try ready(purityRail, "purity rail after scrolling")
        XCTAssertEqual(sortRail.frame.minY, headerY, accuracy: 12)
        XCTAssertTrue(!card.exists || card.frame.midY < beforeY - 8,
                      "The wallpaper grid must move under the pinned controls")
        attach("home-scrolled-glass-rails", in: app)
    }

    func testLockedPurityRequiresAuthorization() throws {
        let app = launch()
        try expandPurity(in: app)
        let rail = app.scrollViews["home.purityMenu"].firstMatch
        try ready(rail, "purity rail")
        let sketchy = app.buttons["home.purity.sketchyOnly"].firstMatch
        let nsfw = app.buttons["home.purity.nsfw"].firstMatch
        try reveal(nsfw, on: rail)
        XCTAssertFalse(nsfw.isSelected)
        try reveal(sketchy, on: rail, towardTrailing: false)
        sketchy.tap()
        let input = app.secureTextFields["apiKey.input"].firstMatch
        let validate = app.buttons["apiKey.validate"].firstMatch
        try visible(input, "credential entry for locked content")
        try visible(validate, "validate key button")
        XCTAssertFalse(validate.isEnabled, "A fresh simulator has no key to validate")
        try tap(app.navigationBars.buttons["完成"].firstMatch, "dismiss authorization without a key")
        try expect("Authorization sheet closes") { !input.exists }
        try selected(app.buttons["home.purity.sfw"].firstMatch, "SFW remains selected")
        XCTAssertFalse(sketchy.isSelected)
    }

    func testNativeSearchResultsAndRemovableHistory() throws {
        let app = launch()
        try tap(searchTab(in: app), "native bottom search tab")
        let field = id("search.field", in: app)
        try ready(field, "native search field")
        XCTAssertGreaterThan(field.frame.midY, app.frame.midY, "Search entry belongs to the bottom bar")
        attach("search-native-entry", in: app)
        field.tap()
        let query = "nature"
        // Submit from the actual system SearchField, as in the reference.
        field.typeText(query + "\n")
        try checkCollection("“\(query)” 的搜索结果", in: app)
        try ready(id("collection.togglePurity", in: app), "results-header purity toggle")
        try selected(id("collection.purity.sfw", in: app), "public SFW results purity")
        try ready(id("collection.filters", in: app), "results-header filter button")
        try visible(wallpapers(in: app).firstMatch, "public SFW nature results", timeout: 30)
        attach("search-results-nature", in: app)
        try returnFromCollection(in: app)
        try visible(field, "restored search field")
        try expect("Returning to search retains the submitted query") { field.value as? String == query }
        let history = id("search.history.\(query)", in: app)
        try visible(history, "submitted term in history")
        attach("search-retained-history", in: app)
        try tap(id("search.history.delete.\(query)", in: app), "delete the submitted history row")
        try expect("Removed history must no longer expose the submitted row") { !history.exists }
        XCTAssertEqual(field.value as? String, query, "Deleting a history entry must not erase the draft")
    }

    func testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed() throws {
        let app = launch()
        let card = wallpapers(in: app).firstMatch
        try visible(card, "public SFW wallpaper", timeout: 30)
        try tap(card, "open a public SFW wallpaper")
        let back = app.buttons["detail.back"].firstMatch
        let info = app.buttons["detail.info"].firstMatch
        try ready(back, "preview back")
        try visible(id("detail.metadata", in: app), "resolution and file size")
        try ready(info, "information control")
        try ready(id("detail.more", in: app), "more control")
        try ready(app.buttons["detail.save"].firstMatch, "original save control (do not request Photos access)")
        try ready(app.buttons["detail.favorite"].firstMatch, "local favorite control")
        XCTAssertFalse(tab(0, in: app).isHittable, "The immersive view has no usable root dock")
        let zoom = app.buttons["detail.zoom"].firstMatch
        try visible(zoom, "loaded wallpaper framing control", timeout: 40)
        try ready(app.buttons["detail.relatedHandle"].firstMatch, "similar wallpapers handle")
        attach("detail-immersive-wallpaper", in: app)

        app.swipeUp()
        let related = id("detail.related", in: app)
        try visible(related, "similar wallpapers shelf")
        let relatedCard = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier MATCHES %@", "detail[.]related[.][a-zA-Z0-9]{6}")).firstMatch
        let empty = id("detail.related.empty", in: app)
        // Some real public responses contain only the current wallpaper. Do
        // not interpret a network error or an endless spinner as valid empty.
        try expect("The shelf must load public SFW cards or a confirmed empty state", timeout: 35) {
            relatedCard.isHittable || empty.isHittable
        }
        XCTAssertFalse(zoom.isHittable, "The up-swipe exposes the shelf instead of the hero controls")
        attach("detail-related-wallpapers", in: app)

        let panel = id("detail.infoPanel", in: app)
        try tap(info, "open information popover")
        try visible(panel, "information popover")
        attach("detail-information-panel", in: app)
        try tap(info, "close the anchored information popover")
        try expect("Information popover closes") { !panel.exists }
        try tap(back, "return from wallpaper detail")
        try ready(app.buttons["home.togglePurity"].firstMatch, "returned home feed")
        try selected(tab(0, in: app), "returned home tab")
    }

    func testNativeTabLensAndDiscoveryCollection() throws {
        let app = launch()
        let home = tab(0, in: app)
        let discover = tab(1, in: app)
        try ready(home, "native home tab")
        try ready(discover, "native discovery tab")
        try selected(home, "initial home tab")
        XCTAssertLessThan(home.frame.midX, discover.frame.midX)
        let center = CGVector(dx: 0.5, dy: 0.5)
        attach("navigation-drag-before", in: app)
        // Public XCUITest element-relative drag. No coordinate tap or fallback selection.
        home.coordinate(withNormalizedOffset: center).press(forDuration: 0.45,
            thenDragTo: discover.coordinate(withNormalizedOffset: center), withVelocity: .slow,
            thenHoldForDuration: 0.20)
        try selected(discover, "discovery tab after dragging")
        XCTAssertFalse(home.isSelected)
        let seeAll = id("discover.seeAll.space", in: app)
        try ready(seeAll, "discovery space section action")
        try ready(searchTab(in: app), "discovery search tab")
        attach("navigation-drag-after", in: app)
        try tap(seeAll, "see all space wallpapers")
        try checkCollection("太空", in: app)
        try visible(wallpapers(in: app).firstMatch, "public SFW space wallpapers", timeout: 30)
        attach("discover-space-collection", in: app)
        try returnFromCollection(in: app)
        try ready(seeAll, "returned discovery section")
        let favorites = tab(2, in: app)
        try tap(favorites, "favorites tab")
        try selected(favorites, "favorites tab")
        try visible(id("favorites.screen", in: app), "local favorites screen")
        try ready(searchTab(in: app), "favorites search tab")
        attach("favorites-root", in: app)
        try tap(home, "return to home tab")
        try selected(home, "restored home tab")
    }

    func testSettingsTabShowsAppearanceAndReturnsHome() throws {
        let app = launch()
        let settings = tab(3, in: app)
        try tap(settings, "settings tab")
        try visible(id("settings.appearance", in: app), "settings appearance control")
        try selected(settings, "settings tab")
        try ready(searchTab(in: app), "settings search tab")
        let home = tab(0, in: app)
        try tap(home, "return from settings")
        try selected(home, "restored home tab")
    }

    private func launch() -> XCUIApplication {
        // Fail fast: never run AX snapshots, a second app launch, or app termination
        // as failure diagnostics. The runner supervises each hung process externally.
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_CN",
                               "-discover.purity", "sfw"]
        app.launch()
        return app
    }

    private func id(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    private func sort(_ key: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["home.sort.\(key)"].firstMatch
    }

    private func wallpapers(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper."))
    }

    private func tab(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                 "navigation.tab.\(index)", tabs[index])).firstMatch
    }

    private func searchTab(in app: XCUIApplication) -> XCUIElement {
        let native = app.tabBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@",
            "navigation.search", ["搜索", "搜索壁纸", "Search"])).firstMatch
        // System AX can expose the search-role button as a sibling of the tab bar.
        return native.exists ? native : app.buttons["navigation.search"].firstMatch
    }

    private func checkCollection(_ title: String, in app: XCUIApplication) throws {
        try visible(id("collection.screen", in: app), "collection screen")
        let heading = id("collection.title", in: app)
        try visible(heading, "collection header")
        XCTAssertEqual(heading.label, title)
    }

    private func returnFromCollection(in app: XCUIApplication) throws {
        try tap(id("collection.back", in: app), "collection back")
        try expect("Returned from collection") { !self.id("collection.screen", in: app).exists }
    }

    private func expansion(of toggle: XCUIElement) throws -> Bool {
        var value: String?
        try expect("Purity arrow exposes an expansion value") {
            value = toggle.value as? String
            return value == "已展开" || value == "已收起"
        }
        return value == "已展开"
    }

    private func expandPurity(in app: XCUIApplication) throws {
        let toggle = app.buttons["home.togglePurity"].firstMatch
        try ready(toggle, "purity arrow")
        if try !expansion(of: toggle) { toggle.tap() }
    }

    private func checkPurity(_ expanded: Bool, in app: XCUIApplication) throws {
        let toggle = app.buttons["home.togglePurity"].firstMatch
        let sfw = app.buttons["home.purity.sfw"].firstMatch
        let filters = app.buttons["home.filters"].firstMatch
        try visible(toggle, "purity arrow")
        try expect("Only the second row changes visibility") {
            toggle.value as? String == (expanded ? "已展开" : "已收起") && filters.exists == expanded
        }
        if expanded { try selected(sfw, "safe content") } else { XCTAssertFalse(sfw.exists) }
    }

    private func reveal(_ option: XCUIElement, on rail: XCUIElement, towardTrailing: Bool = true) throws {
        // Each swipe targets the real scroll view; never tap guessed screen coordinates.
        for trailing in [towardTrailing, !towardTrailing] {
            for _ in 0..<2 {
                if option.isHittable { return }
                if trailing { rail.swipeLeft() } else { rail.swipeRight() }
            }
        }
        try ready(option, "option reachable by horizontal scrolling")
    }

    private func attach(_ name: String, in app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func tap(_ element: XCUIElement, _ name: String) throws {
        try ready(element, name)
        element.tap()
    }

    private func visible(_ element: XCUIElement, _ name: String, timeout: TimeInterval = 12) throws {
        guard element.waitForExistence(timeout: timeout) else {
            XCTFail("Missing \(name)")
            throw MissingUI.contract
        }
    }

    private func ready(_ element: XCUIElement, _ name: String) throws {
        try expect("\(name) must be hittable") { element.isHittable }
    }

    private func selected(_ element: XCUIElement, _ name: String) throws {
        try expect("\(name) must expose AX selected") { element.isSelected }
    }

    private func expect(_ message: String, timeout: TimeInterval = 12, _ predicate: () -> Bool) throws {
        // This bounds polling, not a synchronous AX IPC. xcodebuild's per-case
        // timeout and the host process watchdog supply the actual hard bounds.
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        repeat {
            if predicate() { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail(message)
        throw MissingUI.contract
    }
}
