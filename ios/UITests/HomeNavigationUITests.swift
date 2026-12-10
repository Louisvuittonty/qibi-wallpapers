import UIKit
import XCTest

/// Real iOS 26 UI. Public SFW data or an explicit offline simulator fixture; never use real keys.
/// Full-screen screenshots and AX geometry are evidence, not a material/visual approval.
@MainActor
final class HomeNavigationUITests: XCTestCase {
    private enum MissingUI: Error { case contract }
    private let sorts = ["random", "latest", "popular", "toplist", "favorites", "views"]
    private let directions = ["全部", "横向", "纵向"]
    private enum DockTab: Int, CaseIterable {
        case home = 0, favorites = 2, settings = 3

        var label: String {
            switch self {
            case .home: "首页"
            case .favorites: "收藏"
            case .settings: "设置"
            }
        }
    }

    func testHomeSortRailAndRankingRange() throws {
        let app = launch(preferences: ["-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-home-motion"])
        let rail = app.scrollViews["home.sortMenu"].firstMatch
        try ready(rail, "horizontal sort scroll view")
        _ = try assertNativeSortGlass(in: app)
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
        let opener = app.buttons["home.topRangeMenu"].firstMatch
        let week = app.buttons["home.topRange.1w"].firstMatch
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
        XCTAssertFalse(app.buttons["home.topRange.1w"].firstMatch.exists)
        app.terminate()
        app.launch()
        try checkPurity(!original, in: app)
        try tap(toggle, "restore original purity expansion")
        try checkPurity(original, in: app)
    }

    func testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue() throws {
        let app = launch()
        let filters = app.buttons["home.filters"].firstMatch
        try tap(filters, "home filters")
        let cancel = app.buttons["filters.cancel"].firstMatch
        let apply = app.buttons["filters.apply"].firstMatch
        try ready(cancel, "close filter sheet")
        try ready(apply, "apply filter sheet")
        let control = app.segmentedControls["filters.ratio.segments"].firstMatch
        try visible(control, "direction segmented control")
        let options = directions.map { control.buttons[$0].firstMatch }
        for option in options { try ready(option, "visible direction") }
        let frames = options.map(\.frame)
        XCTAssertLessThan(frames[0].midX, frames[1].midX)
        XCTAssertLessThan(frames[1].midX, frames[2].midX)
        XCTAssertEqual(frames[0].midY, frames[2].midY, accuracy: 4, "All directions share one horizontal rail")
        let switches = ["general", "anime", "people"].map { app.switches["filters.category.\($0)"].firstMatch }
        for item in switches { try ready(item, "composable category switch") }
        // Exactly ONE scoped AX snapshot, inspected in memory. Do not poll the
        // entire application separately for every deleted legacy control.
        let content = app.scrollViews.containing(.switch, identifier: "filters.category.general").firstMatch
        try visible(content, "filter content scroll view")
        let snapshot = try content.snapshot()
        let nodes = flatten(snapshot)
        attach("home-filters-minimal", in: app)
        attachJSON("filters-ax-contract", ["nodes": nodes.map { node in
            ["type": node.elementType.rawValue, "label": node.label,
             "identifier": node.identifier, "frame": rect(node.frame)] as [String: Any]
        }])
        let texts = Set(nodes.filter { $0.elementType == .staticText }.map(\.label).filter { !$0.isEmpty })
        XCTAssertTrue(texts.isSubset(of: Set(["方向", "类型", "全部", "横向", "纵向", "综合", "动漫", "人物"])),
                      "Filter content must contain only direction/category labels, not grading, advanced controls, reset or explanation: \(texts)")
        // SwiftUI's Toggle can contain a second native Switch AX node. Count
        // outer semantic controls, not their implementation descendants.
        let switchNodes = categoryControls(in: snapshot)
        XCTAssertEqual(switchNodes.count, 3, "Exactly three independent category switches")
        XCTAssertEqual(Set(switchNodes.map(\.label)), Set(["综合", "动漫", "人物"]))
        XCTAssertEqual(Set(switchNodes.map(\.identifier)),
                       Set(["filters.category.general", "filters.category.anime", "filters.category.people"]))
        let allowedIDs: Set<String> = ["filters.ratio", "filters.ratio.segments", "filters.category",
                                       "filters.category.general", "filters.category.anime", "filters.category.people"]
        XCTAssertTrue(nodes.filter { $0.identifier.hasPrefix("filters.") }.allSatisfy { allowedIDs.contains($0.identifier) },
                      "No legacy filter control is permitted, including collapsed advanced controls")
        XCTAssertTrue(nodes.filter { $0.elementType == .button }.allSatisfy { directions.contains($0.label) },
                      "No reset, content-settings or advanced button in the content area")
        try assertSwitches(switches, [true, true, true])
        try selected(options[0], "initial all directions")
        try tapCategorySwitch(switches[0])
        try assertSwitches(switches, [false, true, true])
        try tapCategorySwitch(switches[1])
        try assertSwitches(switches, [false, false, true])
        try tapCategorySwitch(switches[2])
        try assertSwitches(switches, [false, false, true]) // Cannot disable the last category.
        try tapCategorySwitch(switches[0])
        try assertSwitches(switches, [true, false, true])
        options[1].tap()
        try selected(options[1], "landscape draft")
        try tap(apply, "apply combined categories and direction")
        try tap(filters, "reopen applied filters")
        try selected(options[1], "persisted landscape")
        try assertSwitches(switches, [true, false, true])
        attach("home-filters-direction", in: app)
        try tapCategorySwitch(switches[1])
        options[2].tap()
        try tap(cancel, "cancel changed draft")
        try tap(filters, "reopen after cancellation")
        try selected(options[1], "cancel must retain applied direction")
        try assertSwitches(switches, [true, false, true])
    }

    func testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls() throws {
        try checkPinnedMenus(appearance: "1", suffix: "")
    }

    func testDarkPinnedSortButtonsSurviveScrollAndTabReturn() throws {
        try checkPinnedMenus(appearance: "2", suffix: "-dark")
    }

    func testHomeSortingSurvivesRepeatedColdLaunchAndForeground() throws {
        let app = launch(preferences: ["-appearance": "1", "-discover.sort": "latest"],
                         extraArguments: ["--qibi-test-presentation"])
        let latest = sort("latest", in: app)
        for launchIndex in 1...3 {
            try ready(latest, "sorting button after cold launch \(launchIndex)")
            try selected(latest, "stored sorting after cold launch \(launchIndex)")
            try ready(app.buttons["home.togglePurity"].firstMatch, "adjacent arrow remains usable")
            attach("home-sort-cold-\(launchIndex)", in: app)
            if launchIndex < 3 {
                app.terminate()
                app.launch()
            }
        }
        XCUIDevice.shared.press(.home)
        app.activate()
        try ready(latest, "real sorting button after background and foreground")
        try selected(latest, "same sorting after returning to the foreground")
        attach("home-sort-foreground", in: app)
    }

    private func checkPinnedMenus(appearance: String, suffix: String) throws {
        // A mutable sort must not be pinned by NSArgumentDomain; establish
        // Latest through the same real control that the user operates.
        let app = launch(preferences: ["-appearance": appearance, "-home.showsPurity": "YES"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-home-motion"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let sortRail = app.scrollViews["home.sortMenu"].firstMatch
        let purityRail = app.scrollViews["home.purityMenu"].firstMatch
        try ready(feed, "wallpaper feed")
        try ready(sortRail, "pinned sort rail")
        try ready(purityRail, "pinned purity rail")
        let material = try assertNativeSortGlass(in: app)
        let latest = sort("latest", in: app)
        try reveal(latest, on: sortRail)
        if !latest.isSelected { try tap(latest, "establish Latest through its real button") }
        try selected(latest, "Latest before the scroll and tab round trip")
        try ready(latest, "a real visible sorting button, not just an empty scroll-view frame")
        XCTAssertGreaterThan(latest.frame.width, 44)
        let first = feed.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper.")).firstMatch
        try visible(first, "public SFW wallpaper metadata", timeout: 35)
        try ready(first, "public SFW wallpaper")
        let cardID = first.identifier
        let card = feed.buttons[cardID].firstMatch
        let beforeCard = card.frame
        let beforeSort = sortRail.frame
        let beforePurity = purityRail.frame
        let beforeFeed = feed.frame
        try requireFullDock(in: app)
        XCTAssertGreaterThan(beforeSort.width, 200,
                             "The top sorting menu must receive the remaining header width, not collapse to zero")
        attach("home-before-scroll-glass-rails" + suffix, in: app)
        // Drag through a wallpaper column rather than the transparent centre
        // gutter of this two-column masonry grid. Coordinates are viewport-relative.
        let gestureStart = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.75))
        let gestureEnd = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.22))
        gestureStart.press(forDuration: 0.02, thenDragTo: gestureEnd, withVelocity: .fast, thenHoldForDuration: 0)
        try expect("A real vertical swipe must move the wallpaper under the pinned header") {
            !card.exists || card.frame.midY < beforeCard.midY - 24
        }
        try requireFullDock(in: app)
        try ready(sortRail, "sort rail after scrolling")
        try ready(purityRail, "purity rail after scrolling")
        let afterSort = sortRail.frame
        let afterPurity = purityRail.frame
        let afterFeed = feed.frame
        let afterCard = card.exists ? card.frame : .null
        XCTAssertGreaterThan(afterSort.width, 200,
                             "The top sorting menu must remain visible after a vertical feed swipe")
        try ready(latest, "real sorting button after scrolling")
        attach("home-scrolled-glass-rails" + suffix, in: app)
        attachJSON("home-scroll" + suffix + "-geometry", [
            "source": "offline-simulator-color-bands; no key; no sensitive images; no screenshot reconstruction",
            "nativeMaterialBefore": material, "nativeMaterialAfter": try assertNativeSortGlass(in: app),
            "gesture": "viewport-relative upward drag through the left wallpaper column", "cardID": cardID,
            "screen": rect(app.frame), "beforeFeed": rect(beforeFeed), "afterFeed": rect(afterFeed),
            "beforeSort": rect(beforeSort), "afterSort": rect(afterSort),
            "beforePurity": rect(beforePurity), "afterPurity": rect(afterPurity),
            "beforeCard": rect(beforeCard), "afterCard": afterCard.isNull ? [:] : rect(afterCard),
            "visualReviewRequired": "Compare unmodified full-screen PNGs: wallpaper behind status bar, no white/gray hard boundary. AX geometry alone cannot certify pixels.",
        ])
        XCTAssertEqual(afterSort.minY, beforeSort.minY, accuracy: 12)
        XCTAssertEqual(afterPurity.minY, beforePurity.minY, accuracy: 12)
        XCTAssertTrue(afterCard.isNull || afterCard.midY < beforeCard.midY - 24,
                      "The same wallpaper must actually move upward under the pinned controls")
        XCTAssertEqual(afterFeed.minY, beforeFeed.minY, accuracy: 2, "Only the content, not the viewport, scrolls")
        XCTAssertEqual(afterFeed.width, beforeFeed.width, accuracy: 2)
        if appearance == "2" {
            try tap(tab(.settings, in: app), "settings before returning to the dark home")
            try tap(tab(.home, in: app), "return to dark home")
            try ready(latest, "sorting button remains visible after a tab round trip")
            let random = sort("random", in: app)
            try reveal(random, on: sortRail, towardTrailing: false)
            try tap(random, "visible random sort after returning home")
            try selected(random, "random actually selected")
            attach("home-dark-sort-after-tab-return", in: app)
        }
        // Native safeAreaBar's AX viewport may start below the status bar even
        // when UIScrollView draws beneath it. Do not mistake AX bounds for pixels:
        // the unmodified full-screen before/after images are the visual gate.
    }

    func testLockedPurityRequiresAuthorization() throws {
        let app = launch(preferences: ["-discover.purity": "all"])
        // Persisted sensitive combinations without a grant must still render SFW only.
        try assertLockedPurities(in: app, prefix: "home")
    }

    func testCollectionLockedPurityRequiresOriginalKeySettings() throws {
        let app = launch()
        try tap(searchTab(in: app), "native search tab")
        let entry = app.scrollViews["search.screen"].firstMatch
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "public nature suggestion")
        try ready(app.buttons["collection.back"].firstMatch, "search collection")
        try assertLockedPurities(in: app, prefix: "collection")
    }

    private func assertLockedPurities(in app: XCUIApplication, prefix: String) throws {
        let rail = app.scrollViews["\(prefix).purityMenu"].firstMatch
        try ready(rail, "three independent purity buttons")
        let keys = ["sfw", "sketchyOnly", "nsfw"]
        let buttons = keys.map { rail.buttons["\(prefix).purity.\($0)"].firstMatch }
        for item in buttons { try ready(item, "purity button") }
        let snapshot = try rail.snapshot()
        let purityIDs = flatten(snapshot).filter { $0.elementType == .button && $0.identifier.hasPrefix("\(prefix).purity.") }.map(\.identifier)
        XCTAssertEqual(Set(purityIDs), Set(keys.map { "\(prefix).purity.\($0)" }))
        XCTAssertEqual(purityIDs.count, 3, "Three separate buttons, not a single mutually exclusive picker")
        try selected(buttons[0], "unauthorized effective SFW")
        XCTAssertFalse(buttons[1].isSelected)
        XCTAssertFalse(buttons[2].isSelected)
        buttons[0].tap()
        try selected(buttons[0], "cannot remove the last effective SFW choice")
        attach("\(prefix)-purity-sfw-locked", in: app)
        for index in [1, 2] {
            try tap(buttons[index], "open original key settings for \(keys[index])")
            let input = app.secureTextFields["apiKey.input"].firstMatch
            let validate = app.buttons["apiKey.validate"].firstMatch
            try visible(input, "original credential field, not filter sheet")
            try visible(validate, "original validate key button")
            XCTAssertFalse(validate.isEnabled, "A guest has no key to validate")
            attach("\(prefix)-purity-\(keys[index])-key-settings", in: app)
            try tap(app.navigationBars.buttons["完成"].firstMatch, "dismiss authorization without a key")
            try ready(rail, "returned purity rail")
            try selected(buttons[0], "SFW remains selected after refusing authorization")
            XCTAssertFalse(buttons[1].isSelected)
            XCTAssertFalse(buttons[2].isSelected)
        }
    }

    func testNativeSearchResultsAndRemovableHistory() throws {
        let app = launch()
        try tap(searchTab(in: app), "native bottom search tab")
        let query = "nature"
        let field = id("search.field", in: app)
        try ready(field, "native search field")
        XCTAssertGreaterThan(field.frame.midY, app.frame.midY, "Search entry belongs to the bottom bar")
        // The input is now absent from results; don't predicate their window on it.
        let window = app.windows.element(boundBy: 0)
        try visible(window, "main content window")
        let entry = window.scrollViews["search.screen"].firstMatch
        try ready(entry.buttons["search.suggestion.\(query)"].firstMatch, "popular search before editing")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Selecting the search tab must not open the keyboard")
        attach("search-native-entry", in: app)
        field.tap()
        field.typeText(query + "\n")

        let back = window.buttons["collection.back"].firstMatch
        try ready(back, "back button in the pushed results header")
        let results = window.scrollViews["collection.screen"].firstMatch
        try visible(results, "collection screen")
        let heading = window.staticTexts["collection.title"].firstMatch
        try visible(heading, "search results header")
        XCTAssertEqual(heading.label, "“\(query)” 的搜索结果")
        // safeAreaBar header is a sibling of the content, not inside its AX tree.
        try ready(window.buttons["collection.togglePurity"].firstMatch, "results-header purity toggle")
        try selected(window.buttons["collection.purity.sfw"].firstMatch, "public SFW results purity")
        try ready(window.buttons["collection.filters"].firstMatch, "results-header filter button")
        let card = results.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper.")).firstMatch
        try visible(card, "public SFW nature results", timeout: 30)
        attach("search-results-nature", in: app)
        try tap(back, "collection back")
        try ready(field, "restored search field")
        try expect("Returned from collection") { !results.exists }
        try expect("Explicit back clears the draft but keeps submitted history") {
            let value = field.value as? String ?? ""
            return value.isEmpty || value == "搜索" || value == "Search"
        }
        let history = entry.buttons["search.history.\(query)"].firstMatch
        try visible(history, "submitted term in history")
        attach("search-retained-history", in: app)
        try tap(entry.buttons["search.history.delete.\(query)"].firstMatch, "delete the submitted history row")
        try expect("Removed history must no longer expose the submitted row") { !history.exists }
        XCTAssertFalse((field.value as? String ?? "").contains(query), "Deleting history must not restore the cleared query")
    }

    func testManualSearchAndSuggestionUseOneMatchingHeader() throws {
        let app = launch(preferences: ["-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-search-lifecycle"])
        try requireFullDock(in: app)
        let beforeY = self.tab(.home, in: app).frame.midY
        attach("search-header-home", in: app)
        try tap(searchTab(in: app), "native search")
        let entry = app.scrollViews["search.screen"].firstMatch
        let field = id("search.field", in: app)
        let window = app.windows.element(boundBy: 0)
        try visible(window, "main content window")
        func currentEditors() throws -> [XCUIElementSnapshot] {
            let bounds = app.frame
            return flatten(try window.snapshot()).filter {
                ($0.elementType == .searchField || $0.elementType == .textField) &&
                    $0.frame.width > 30 && $0.frame.height > 18 && bounds.contains($0.frame)
            }
        }
        func checkCollapsedEntry() throws {
            try ready(field, "the sole system search field")
            let previous = self.tab(.home, in: app)
            try ready(previous, "left compact Home return button")
            XCTAssertFalse(self.tab(.favorites, in: app).isHittable, "Favorites must be folded out of the search-entry dock")
            XCTAssertFalse(self.tab(.settings, in: app).isHittable, "Settings must be folded out of the search-entry dock")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Selecting Search doesn't focus the field")
            XCTAssertEqual(try currentEditors().count, 1, "Never draw a second search input above the dock")
            XCTAssertEqual(previous.frame.midY, field.frame.midY, accuracy: 12, "Compact Home and search field share one row")
            XCTAssertEqual(field.frame.midY, beforeY, accuracy: 16, "The old dock row becomes the input row")
            XCTAssertLessThan(previous.frame.maxX, field.frame.minX + 4, "Home sits to the left of the field")
            XCTAssertGreaterThan(field.frame.width, app.frame.width * 0.53, "The field expands into the right-hand space")
        }
        try checkCollapsedEntry()
        attach("search-header-entry", in: app)
        for round in 1...3 {
            try tap(self.tab(.home, in: app), "the compact button returns to Home, round \(round)")
            try ready(app.scrollViews["home.wallpaperScroll"].firstMatch, "Home after leaving the compact bar")
            try requireFullDock(in: app)
            try tap(searchTab(in: app), "reenter Search, round \(round)")
            try checkCollapsedEntry()
        }
        let back = window.buttons["collection.back"].firstMatch
        let title = window.staticTexts["collection.title"].firstMatch
        let fold = window.buttons["collection.togglePurity"].firstMatch
        func checkedHeader(_ term: String) throws -> CGRect {
            try ready(back, "single custom result back")
            try visible(title, "single result title")
            try ready(fold, "result expansion button")
            XCTAssertEqual(title.label, "“\(term)” 的搜索结果")
            let nodes = flatten(try window.snapshot())
            let header = nodes.filter { $0.identifier == "collection.back" && !$0.frame.isEmpty }
            XCTAssertEqual(header.count, 1)
            XCTAssertFalse(nodes.contains { node in
                node.elementType == .navigationBar && node.frame.height > 10 && node.frame.intersects(window.frame)
            }, "No second system navigation bar above the results")
            XCTAssertFalse(nodes.contains { node in
                node.elementType == .staticText && node.label == term && node.frame.midY < title.frame.minY
                    && !node.frame.isEmpty
            }, "No bare query title above the shared title")
            try requireFullDock(in: app)
            XCTAssertTrue(try currentEditors().isEmpty, "Results have a search glyph, not a second search field")
            XCTAssertFalse(field.isHittable)
            return back.frame
        }
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "built-in suggestion")
        let suggestedFrame = try checkedHeader("nature")
        attach("search-header-suggested", in: app)
        try tap(back, "return to search entry")
        try checkCollapsedEntry()
        try expect("Returning from a suggestion clears the input") {
            let value = field.value as? String ?? ""
            return value.isEmpty || value == "搜索" || value == "Search"
        }
        field.tap()
        let keyboard = app.keyboards.firstMatch
        try visible(keyboard, "software keyboard for manual entry")
        field.typeText("cos")
        try expect("typed term is still in the editing field") { field.value as? String == "cos" }
        XCTAssertFalse(back.exists, "Typing must not navigate until submit")
        attach("search-header-typing", in: app)
        let submit = keyboard.buttons.matching(NSPredicate(format: "label IN %@", ["搜索", "Search", "search"])).firstMatch
        try tap(submit, "real keyboard Search key")
        try expect("keyboard dismisses after submitting") { !keyboard.exists }
        let manualFrame = try checkedHeader("cos")
        XCTAssertEqual(manualFrame.midY, suggestedFrame.midY, accuracy: 3, "No extra height above the real header")
        XCTAssertEqual(manualFrame.midX, suggestedFrame.midX, accuracy: 3)
        attach("search-header-manual", in: app)
        try tap(back, "one back returns directly to the entry")
        try ready(entry.buttons["search.history.cos"].firstMatch, "recorded manual term")
        XCTAssertFalse(title.exists)
        try checkCollapsedEntry()
        attach("search-header-entry-return", in: app)
    }

    func testRepeatedButtonReturnsRestoreNativeSearchDock() throws {
        try checkRepeatedSearchReturns(nonanimated: false)
    }

    func testNonanimatedButtonReturnsRestoreNativeSearchDock() throws {
        try checkRepeatedSearchReturns(nonanimated: true)
    }

    private func checkRepeatedSearchReturns(nonanimated: Bool) throws {
        let app = launch(preferences: ["-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-search-lifecycle"] +
                            (nonanimated ? ["--qibi-test-nonanimated-search-return"] : []))
        let entry = app.scrollViews["search.screen"].firstMatch
        let field = id("search.field", in: app)
        let state = app.staticTexts["search.stateProof"].firstMatch
        let events = app.staticTexts["search.returnProof"].firstMatch
        let back = app.buttons["collection.back"].firstMatch
        let label = nonanimated ? "search-no-animation" : "search-repeated-button"
        var rounds: [[String: String]] = []
        try tap(searchTab(in: app), "enter native Search without focusing")
        for (index, term) in ["nature", "nature", "cosplay", "nature"].enumerated() {
            try ready(field, "the sole input before round \(index)")
            if index == 1 || index == 3 {
                try tap(tab(.home, in: app), "leave the compact entry for Home")
                try requireFullDock(in: app)
                try tap(searchTab(in: app), "reenter the compact search dock")
                try ready(field, "entry after returning from Home")
            }
            let trigger = index == 1 || index == 3 ? "history" : "suggestion"
            try tap(entry.buttons["search.\(trigger).\(term)"].firstMatch, "submit \(term) from \(trigger) round \(index)")
            try ready(back, "native result for repeated return")
            try ready(app.scrollViews["collection.screen"].buttons["wallpaper.qa0000"].firstMatch,
                      "the result has real fixture rows before pop")
            try requireFullDock(in: app)
            let before = state.label
            XCTAssertTrue(before.hasPrefix("route=1;retained=1;search=1;"))
            try tap(back, "return by the same visible button")
            // Preserve a real screen and non-secret model state before raising
            // a failure, distinguishing a missing completion from provider/AX.
            let deadline = ProcessInfo.processInfo.systemUptime + 12
            var finalized = false
            repeat {
                finalized = state.label.hasPrefix("route=0;retained=0;search=1;")
                if finalized { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
            } while ProcessInfo.processInfo.systemUptime < deadline
            if !finalized {
                attach(label + "-failure", in: app)
                attachJSON(label + "-failure-geometry", ["state": state.label, "events": events.label])
            }
            XCTAssertTrue(finalized, "Actual pop completion must finalize the retained result before the landing accepts edits")
            try ready(field, "the native single input after return \(index)")
            let value = field.value as? String ?? ""
            XCTAssertTrue(value.isEmpty || value == "搜索" || value == "Search")
            XCTAssertFalse(back.exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertFalse(tab(.favorites, in: app).isHittable)
            XCTAssertFalse(tab(.settings, in: app).isHittable)
            XCTAssertTrue(entry.buttons["search.history.\(term)"].exists)
            XCTAssertTrue(events.label.hasSuffix("];finalized"))
            XCTAssertFalse(events.label.contains("valid=0"))
            XCTAssertFalse(events.label.contains("rows=0"))
            rounds.append(["before": before, "after": state.label, "events": events.label])
        }
        attach(label + "-restored", in: app)
        attachJSON(label + "-geometry", ["source": "simulator-native-pop-lifecycle",
                                         "nonanimated": nonanimated, "rounds": rounds])
    }

    func testSearchDetailShortcutAndImageOnlyTapPreserveZoom() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-search-return",
                                          "--qibi-test-search-detail-actions"])
        let back = app.buttons["detail.back"].firstMatch
        let shortcut = app.buttons["detail.backToSearch"].firstMatch
        let info = app.buttons["detail.info"].firstMatch
        let save = app.buttons["detail.save"].firstMatch
        let handle = app.buttons["detail.relatedHandle"].firstMatch
        let gallery = app.scrollViews["detail.galleryScroll"].firstMatch
        let preview = id("detail.preview", in: app)
        let statusBar = app.statusBars.firstMatch
        let hiddenTargets = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ OR identifier BEGINSWITH %@",
            ["detail.back", "detail.backToSearch", "detail.metadata", "detail.info", "detail.more", "detail.save",
             "detail.favorite", "detail.actionBar", "detail.zoom", "detail.flip", "detail.crop", "detail.tools",
             "detail.relatedHandle", "detail.related", "detail.relatedMore", "detail.relatedRetry"], "detail.related."))

        func zoomRatio(_ target: Double, _ reason: String) throws -> Double {
            var ratio: Double?
            try expect("\(reason): detail.preview must report zoom/fill near \(target)") {
                guard preview.exists else { return false }
                let value = preview.value
                ratio = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap { Double($0) }
                return ratio.map { abs($0 - target) <= 0.025 } ?? false
            }
            return try XCTUnwrap(ratio)
        }
        func assertChromeRestored() throws {
            try expect("Header, save and related handle remain usable in chrome mode") {
                back.isHittable && shortcut.isHittable && info.isHittable && save.isHittable && handle.isHittable
            }
        }
        func assertImageOnly() throws {
            try expect("Image-only must expose no header, photo controls, or related shelf/cards in AX") {
                !hiddenTargets.firstMatch.exists
            }
        }
        func assertSamePreviewFrame(as before: CGRect) {
            let after = preview.frame
            XCTAssertEqual(after.minX, before.minX, accuracy: 3, "Chrome must not shift the image horizontally")
            XCTAssertEqual(after.minY, before.minY, accuracy: 3, "Chrome must not shift the image vertically")
            XCTAssertEqual(after.width, before.width, accuracy: 3)
            XCTAssertEqual(after.height, before.height, accuracy: 3)
        }

        let home = app.scrollViews["home.wallpaperScroll"].firstMatch
        try tap(home.buttons["wallpaper.qa0000"].firstMatch, "open a Home fixture artwork")
        try ready(back, "ordinary detail back on Home")
        XCTAssertFalse(shortcut.exists, "The Search shortcut is not a Home artwork action")
        try tap(back, "return to Home")

        let entry = app.scrollViews["search.screen"].firstMatch
        let field = id("search.field", in: app)
        let results = app.scrollViews["collection.screen"].firstMatch
        let resultBack = app.buttons["collection.back"].firstMatch
        let title = app.staticTexts["collection.title"].firstMatch
        let requests = app.staticTexts["collection.requestProof"].firstMatch
        try tap(searchTab(in: app), "open native Search")
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "submit the nature suggestion")
        try ready(results.buttons["wallpaper.qa0500"].firstMatch, "first nature result page")
        let card = results.buttons["wallpaper.qa0513"].firstMatch
        try scrollToNewFixtureCard("qa0513", in: results, reason: "browse to an artwork on the second result page")
        try visible(requests, "offline search request trace")
        let originalRequests = requests.label
        let originalCardFrame = card.frame
        XCTAssertEqual(title.label, "“nature” 的搜索结果")
        try tap(card, "open the browsed Search artwork")
        try assertChromeRestored()
        let backFrame = back.frame, shortcutFrame = shortcut.frame, infoFrame = info.frame
        XCTAssertEqual(backFrame.midY, shortcutFrame.midY, accuracy: 4, "Both back controls are on the same header row")
        XCTAssertEqual(shortcutFrame.midY, infoFrame.midY, accuracy: 4)
        XCTAssertLessThan(backFrame.midX, shortcutFrame.midX, "The shortcut follows the ordinary back button")
        XCTAssertLessThanOrEqual(backFrame.maxX, shortcutFrame.minX + 2, "Back controls have separate tap targets")
        XCTAssertLessThanOrEqual(shortcutFrame.minX - backFrame.maxX, 24, "The two back controls are adjacent")

        try tap(handle, "expand the related shelf while chrome is visible")
        try ready(app.buttons["detail.related.qa0100"].firstMatch, "a real tappable synthetic related card")
        gallery.swipeDown(velocity: .fast)
        try assertChromeRestored()
        let cover = try zoomRatio(1, "the loaded artwork starts at cover")
        let coverFrame = preview.frame
        XCTAssertFalse(coverFrame.isEmpty, "The loaded artwork has a visible viewport")
        let statusWasExposed = statusBar.exists
        let statusBounds = statusWasExposed ? statusBar.frame : .zero
        let statusFrame = statusBounds.isEmpty || statusBounds.isInfinite ? nil : statusBounds
        attach("search-detail-actions-visible", in: app)

        // Touch the artwork itself, away from overlay targets. Keep the point fixed
        // in the viewport even when the enlarged UIImageView extends beyond it.
        let artwork = app.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.43))
        artwork.tap()
        try assertImageOnly()
        let swipeStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.75))
        swipeStart.press(forDuration: 0.02, thenDragTo: artwork, withVelocity: .fast, thenHoldForDuration: 0)
        try assertImageOnly()
        let hiddenCover = try zoomRatio(cover, "hiding chrome and swiping cannot move to the shelf or change zoom")
        assertSamePreviewFrame(as: coverFrame)
        let hiddenCoverFrame = preview.frame
        XCTAssertEqual(statusBar.exists, statusWasExposed, "Image-only must not change system status-bar visibility")
        if let statusFrame { XCTAssertEqual(statusBar.frame, statusFrame, "The system status bar stays in place") }
        attach("search-detail-actions-image-only", in: app)

        artwork.tap()
        try assertChromeRestored()
        _ = try zoomRatio(cover, "a single tap restores chrome without zooming")
        artwork.doubleTap()
        let visibleZoom = try zoomRatio(2.5, "double tapping restored chrome magnifies the artwork")
        try assertChromeRestored()
        let visibleZoomFrame = preview.frame
        artwork.tap()
        try assertImageOnly()
        _ = try zoomRatio(visibleZoom, "hiding chrome preserves non-default zoom")
        assertSamePreviewFrame(as: visibleZoomFrame)
        artwork.doubleTap()
        let hiddenZoomReset = try zoomRatio(1, "double tapping in image-only returns to cover")
        try assertImageOnly()
        artwork.doubleTap()
        let hiddenZoom = try zoomRatio(2.5, "double tapping in image-only also magnifies")
        try assertImageOnly()
        let hiddenZoomFrame = preview.frame
        artwork.tap()
        try assertChromeRestored()
        let restoredZoom = try zoomRatio(hiddenZoom, "restoring chrome preserves non-default zoom")
        assertSamePreviewFrame(as: hiddenZoomFrame)

        try tap(back, "ordinary back returns only to the result list")
        try ready(resultBack, "retained Search result header")
        try expect("Ordinary back restores the same result viewport without a new scroll gesture") {
            guard card.isHittable else { return false }
            let frame = card.frame
            return abs(frame.midX - originalCardFrame.midX) <= 4 && abs(frame.midY - originalCardFrame.midY) <= 12
        }
        XCTAssertEqual(title.label, "“nature” 的搜索结果")
        XCTAssertFalse(field.isHittable, "Ordinary back does not open the Search landing")
        let retainedCardFrame = card.frame
        let retainedRequests = requests.label
        XCTAssertEqual(retainedRequests, originalRequests, "Ordinary back must not make another Search request")

        func assertLanding(after term: String) throws {
            try ready(field, "restored native Search field")
            try ready(entry.buttons["search.history.\(term)"].firstMatch, "Search landing retains \(term) in history")
            try ready(entry.buttons["search.suggestion.video games"].firstMatch, "Search landing still shows suggestions")
            try expect("Shortcut clears the committed query without clearing history") {
                ["", "搜索", "Search"].contains(field.value as? String ?? "")
            }
            XCTAssertFalse(back.exists, "Detail must be popped")
            XCTAssertFalse(results.exists, "Shortcut must also pop the result list")
            XCTAssertFalse(resultBack.exists)
            let routeProof = app.staticTexts["search.stateProof"].firstMatch
            try expect("Both routes clear only after the actual landing") {
                routeProof.label.hasPrefix("route=0;retained=0;search=1;")
            }
            let events = app.staticTexts["search.returnProof"].firstMatch.label
            XCTAssertTrue(events.contains("completed[detail-shortcut,removed=1,valid=1,rows="))
            XCTAssertTrue(events.hasSuffix("];finalized"))
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Landing is not automatically focused")
            XCTAssertFalse(app.buttons["search.submit"].firstMatch.exists, "No fallback Search entry")
            let window = app.windows.element(boundBy: 0)
            let bounds = window.frame
            let editors = flatten(try window.snapshot()).filter {
                ($0.elementType == .searchField || $0.elementType == .textField) &&
                    $0.frame.width > 30 && $0.frame.height > 18 && bounds.contains($0.frame)
            }
            XCTAssertEqual(editors.count, 1, "Only one visible Search editor on the genuine landing")
            XCTAssertGreaterThan(field.frame.midY, bounds.midY, "The native field is in the bottom dock")
        }

        try tap(card, "reopen the same artwork from retained results")
        try tap(shortcut, "double chevron returns directly to the Search landing")
        try assertLanding(after: "nature")
        attach("search-detail-actions-landing", in: app)
        attachJSON("search-detail-actions-geometry", [
            "source": "offline synthetic wallpapers; preview value is zoomScale / fillScale",
            "back": rect(backFrame), "backToSearch": rect(shortcutFrame), "info": rect(infoFrame),
            "previewCover": rect(coverFrame), "previewCoverImageOnly": rect(hiddenCoverFrame),
            "zoomRatios": ["cover": cover, "imageOnlyCover": hiddenCover, "visibleDoubleTap": visibleZoom,
                           "imageOnlyDoubleTapReset": hiddenZoomReset,
                           "imageOnlyDoubleTap": hiddenZoom, "restored": restoredZoom],
            "statusBarAX": statusFrame.map { rect($0) } ?? [:],
            "visualReview": "Compare the full-screen PNGs for the system status bar and artwork framing.",
            "resultBefore": rect(originalCardFrame), "resultAfterOrdinaryBack": rect(retainedCardFrame),
            "requestsBefore": originalRequests, "requestsAfterOrdinaryBack": retainedRequests
        ])

        // Submit a different term with the real keyboard to prove the landing is
        // editable (rather than a stale rendering), then exercise its shortcut too.
        field.tap()
        let keyboard = app.keyboards.firstMatch
        try visible(keyboard, "native typing after the direct return")
        field.typeText("cos")
        try expect("A new term replaces the empty draft") { field.value as? String == "cos" }
        try tap(keyboard.buttons.matching(NSPredicate(format: "label IN %@", ["搜索", "Search", "search"])).firstMatch,
                "submit a fresh term using the keyboard Search key")
        try ready(resultBack, "fresh result route after using the shortcut")
        XCTAssertEqual(title.label, "“cos” 的搜索结果")
        try tap(results.buttons["wallpaper.qa0000"].firstMatch, "open a fresh Search artwork")
        try tap(shortcut, "direct Search return is reusable for the new artwork")
        try assertLanding(after: "cos")
        XCTAssertTrue(entry.buttons["search.history.nature"].firstMatch.isHittable, "Both submitted terms remain in history")
    }

    func testSearchEdgeBackClearsOnlyAfterCompletedReturn() throws {
        let app = launch(preferences: ["-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-search-return"])
        try tap(searchTab(in: app), "enter Search")
        let entry = app.scrollViews["search.screen"].firstMatch
        let results = app.scrollViews["collection.screen"].firstMatch
        let field = id("search.field", in: app)
        let back = app.buttons["collection.back"].firstMatch
        let title = app.staticTexts["collection.title"].firstMatch
        let motion = app.staticTexts["search.edgeDockMotion"].firstMatch
        var motions: [[String: Int]] = []
        func recordHeldDock(_ phase: String) throws {
            let expected = "\(phase);id=\(motions.count + 1);"
            try expect("Native \(phase) edge swipe must produce fresh visual samples") {
                motion.label.hasPrefix(expected)
            }
            let pairs: [(String, Int)] = motion.label.split(separator: ";").dropFirst().compactMap { token in
                let split = token.split(separator: "=", maxSplits: 1)
                guard split.count == 2, let value = Int(split[1]) else { return nil }
                return (String(split[0]), value)
            }
            let sample = Dictionary(uniqueKeysWithValues: pairs)
            XCTAssertGreaterThanOrEqual(sample["held"] ?? 0, 3, "Observe real frames while the edge pan is held: \(sample)")
            XCTAssertGreaterThanOrEqual(sample["field"] ?? 0, 2, "The real native search field must be visible before release: \(sample)")
            XCTAssertGreaterThanOrEqual(sample["width"] ?? 0, 175, "See the long search field, not just the glyph: \(sample)")
            XCTAssertTrue((2...60).contains(sample["first"] ?? -1), "The entry field should appear while part of the result is still onscreen: \(sample)")
            motions.append(sample)
        }
        func expectEmptyEntry(_ reason: String) throws {
            try ready(field, reason)
            try expect("Explicit return clears the field, not its history") {
                let value = field.value as? String ?? ""
                return value.isEmpty || value == "搜索" || value == "Search"
            }
            XCTAssertFalse(back.exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertTrue(entry.buttons["search.history.nature"].exists)
        }
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "submit recommendation")
        try ready(results.buttons["wallpaper.qa0500"].firstMatch, "real fixture result")
        try tap(results.buttons["wallpaper.qa0500"].firstMatch, "push a detail from search")
        try ready(app.buttons["detail.back"].firstMatch, "detail owns its own return")
        try tap(app.buttons["detail.back"].firstMatch, "return from detail without closing search")
        try ready(back, "search bridge is usable again after a pushed detail")
        XCTAssertEqual(title.label, "“nature” 的搜索结果")
        attach("search-edge-before", in: app)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.47))
        let short = app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.47))
        edge.press(forDuration: 0.08, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.55)
        try ready(back, "a cancelled short edge drag preserves results")
        XCTAssertEqual(title.label, "“nature” 的搜索结果")
        try requireFullDock(in: app)
        XCTAssertFalse(field.isHittable, "A cancelled drag cannot expose an editable empty search")
        attach("search-edge-cancelled", in: app)
        try recordHeldDock("cancelled")
        let returnProof = app.staticTexts["search.returnProof"].firstMatch
        try expect("Cancelled native return leaves the session valid until its completion") {
            returnProof.label.contains("cancelled[coordinator,removed=0,valid=1,rows=")
        }
        let grid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.67))
        grid.press(forDuration: 0.04,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.38)),
                   withVelocity: .fast, thenHoldForDuration: 0.05)
        XCTAssertTrue(back.isHittable, "A vertical feed scroll must not pop the search")
        edge.press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.47)),
                   withVelocity: .slow, thenHoldForDuration: 0.35)
        try expectEmptyEntry("completed native left-edge return")
        try recordHeldDock("completed")
        try expect("Feed survives until the final native pop completion, then is cleared") {
            returnProof.label.contains("completed[coordinator,removed=1,valid=1,rows=") &&
                returnProof.label.contains("];finalized")
        }
        XCTAssertFalse(returnProof.label.contains("valid=0"), "No premature session invalidation during the pop")
        XCTAssertFalse(returnProof.label.contains("rows=0"), "The old result feed is kept until the native animation ends")
        attach("search-edge-return-cleared", in: app)
        try tap(entry.buttons["search.history.nature"].firstMatch, "history remains usable")
        try ready(back, "reopened result")
        try tap(back, "button back uses the same clearing path")
        try expectEmptyEntry("button return also clears")
        attach("search-edge-button-cleared", in: app)
        field.tap()
        field.typeText("cos")
        let keyboard = app.keyboards.firstMatch
        try tap(keyboard.buttons.matching(NSPredicate(format: "label IN %@", ["搜索", "Search", "search"])).firstMatch,
                "manual keyboard submission")
        try ready(back, "manual result")
        XCTAssertEqual(title.label, "“cos” 的搜索结果")
        try requireFullDock(in: app)
        edge.press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.47)),
                   withVelocity: .slow, thenHoldForDuration: 0.35)
        try expectEmptyEntry("manual result edge return clears")
        try recordHeldDock("completed")
        XCTAssertTrue(entry.buttons["search.history.cos"].exists)
        attach("search-edge-manual-cleared", in: app)
        attachJSON("search-edge-transition-geometry", [
            "source": "simulator-native-transition-coordinator", "events": returnProof.label,
            "heldDock": motions, "scope": "lifecycle-and-native-field-before-release-not-device-frame-rate"
        ])
    }

    func testAuthorizedRelatedScopeIncludesOtherPurityTiers() throws {
        // Explicitly select all tiers; the stored grant alone must not widen a Safe-origin shelf.
        let app = launch(preferences: ["-discover.sort": "latest", "-discover.purity": "all",
                                      "-home.showsPurity": "YES", "-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-authorized-preview",
                                          "--qibi-test-related-scope"])
        for tier in ["sfw", "sketchyOnly", "nsfw"] {
            try selected(app.buttons["home.purity.\(tier)"].firstMatch, "explicit all-tier Home: \(tier)")
        }
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try ready(feed.buttons["wallpaper.qa8001"].firstMatch, "authenticated all-tier feed has a Sketchy card")
        try tap(feed.buttons["wallpaper.qa0001"].firstMatch, "open the same SFW source as the Safe-only test")
        try tap(app.buttons["detail.relatedHandle"].firstMatch, "show all selected purity tiers")
        let related = id("detail.related", in: app)
        try visible(related, "related shelf with all selected purity tiers")
        for (card, tier) in [("qa0000", "SFW"), ("qa8001", "Sketchy"), ("qa8002", "NSFW")] {
            try visible(app.buttons["detail.related.\(card)"].firstMatch, "synthetic \(tier) similar result")
        }
        XCTAssertFalse(app.buttons["detail.related.qa0001"].exists, "The origin itself is excluded")
        try expect("Both authenticated related pages were accepted, excluding only the source") {
            related.value as? String == "4"
        }
        attach("related-scope-authorized", in: app)

        // Search has its own selection: Safe search must not inherit this all-tier Home mask.
        try tap(app.buttons["detail.back"].firstMatch, "return to all-tier Home")
        try openSafeSearchDetail(in: app)
        try assertSafeRelated(["qa0031"], excluding: "qa0030", in: app)
    }

    func testSafeSelectionRestrictsRelatedWithAnAuthorizedKey() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-discover.purity": "sfw",
                                      "-home.showsPurity": "YES", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-authorized-preview",
                                          "--qibi-test-related-scope", "--qibi-test-safe-related-scope"])
        let safe = app.buttons["home.purity.sfw"].firstMatch
        let sketchy = app.buttons["home.purity.sketchyOnly"].firstMatch
        let adult = app.buttons["home.purity.nsfw"].firstMatch
        try expect("Home has a restored grant (both tiers unlocked), but only Safe is selected") {
            safe.isSelected && sketchy.exists && adult.exists && sketchy.label == "敏感" && adult.label == "成人" &&
                !sketchy.isSelected && !adult.isSelected
        }
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let source = feed.buttons["wallpaper.qa0001"].firstMatch
        try ready(source, "public Home SFW card with an available API grant")
        for restricted in ["qa8001", "qa8002", "qa8003"] {
            XCTAssertFalse(feed.buttons["wallpaper.\(restricted)"].exists, "Safe-only Home excludes \(restricted)")
        }
        try tap(source, "open the Home Safe-only source")
        // The two distinct cards only load with a public `purity=100` like: request on BOTH pages.
        try assertSafeRelated(["qa0010", "qa0011"], excluding: "qa0001", in: app)
        attach("related-scope-safe-only", in: app)

        try tap(app.buttons["detail.related.qa0010"].firstMatch, "open a related card from the Safe shelf")
        try assertSafeRelated(["qa0020"], excluding: "qa0010", in: app)
    }

    private func assertSafeRelated(_ cards: [String], excluding source: String, in app: XCUIApplication) throws {
        try tap(app.buttons["detail.relatedHandle"].firstMatch, "expand Safe-only related shelf for \(source)")
        let related = id("detail.related", in: app)
        try visible(related, "Safe-only related shelf")
        for card in cards {
            try ready(app.buttons["detail.related.\(card)"].firstMatch, "public SFW related card \(card)")
        }
        try expect("Only the expected Safe cards were accepted for \(source)") {
            related.value as? String == "\(cards.count)"
        }
        for excluded in [source, "qa8001", "qa8002", "qa8003"] {
            XCTAssertFalse(app.buttons["detail.related.\(excluded)"].exists, "Safe related shelf excludes \(excluded)")
        }
    }

    private func openSafeSearchDetail(in app: XCUIApplication) throws {
        try tap(searchTab(in: app), "open independent Search")
        let entry = app.scrollViews["search.screen"].firstMatch
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "submit the offline public search")
        try selected(app.buttons["collection.purity.sfw"].firstMatch, "Search Safe selection")
        XCTAssertFalse(app.buttons["collection.purity.sketchyOnly"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["collection.purity.nsfw"].firstMatch.isSelected)
        let results = app.scrollViews["collection.screen"].firstMatch
        try tap(results.buttons["wallpaper.qa0030"].firstMatch, "open the Safe result from Search")
    }

    func testSearchKeepsResultsAcrossHomeAndFavorites() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-appearance": "1", "-search.history": "[]"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-search-return",
                                          "--qibi-test-feed-continuity"])
        let homeFeed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try ready(homeFeed.buttons["wallpaper.qa0200"].firstMatch, "initial Home actually displays wallpapers")
        try scrollToNewFixtureCard("qa0213", in: homeFeed, reason: "Home page two before searching")
        let homeAnchor = homeFeed.buttons["wallpaper.qa0213"].firstMatch
        let initialHomeFrame = homeAnchor.frame
        let results = app.scrollViews["collection.screen"].firstMatch
        let title = app.staticTexts["collection.title"].firstMatch
        let home = tab(.home, in: app), favorite = tab(.favorites, in: app)
        let search = searchTab(in: app), entry = app.scrollViews["search.screen"].firstMatch
        try tap(search, "open Search")
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "submit nature")
        try ready(results.buttons["wallpaper.qa0500"].firstMatch, "initial search results")
        try tap(app.buttons["collection.filters"].firstMatch, "result filters")
        try tapCategorySwitch(id("filters.category.anime", in: app))
        try tap(app.buttons["filters.apply"].firstMatch, "apply result filter")
        try ready(results.buttons["wallpaper.qa0700"].firstMatch, "filtered first page")
        try scrollToNewFixtureCard("qa0713", in: results, reason: "search page two")
        let anchor = results.buttons["wallpaper.qa0713"].firstMatch
        let before = anchor.frame
        let requests = app.staticTexts["collection.requestProof"].firstMatch
        try expect("The filtered search requested exactly pages one and two") { requests.label == "filtered=1,2;all=1,1,2" ||
            requests.label == "filtered=1,2;all=1,2,1,2" }
        let initialRequests = requests.label
        attach("search-return-before", in: app)

        func verify(_ name: String) throws -> CGRect {
            try tap(self.searchTab(in: app), "return to Search from \(name)")
            try ready(anchor, "same filtered page-two card after \(name)")
            XCTAssertEqual(anchor.frame.midY, before.midY, accuracy: 6)
            XCTAssertEqual(anchor.frame.midX, before.midX, accuracy: 3)
            XCTAssertEqual(title.label, "“nature” 的搜索结果")
            XCTAssertEqual(requests.label, initialRequests, "No search request should start merely on return")
            XCTAssertFalse(entry.exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            self.attach("search-return-\(name)", in: app)
            return anchor.frame
        }
        try tap(home, "leave results for Home")
        attach("search-return-home-after-switch", in: app)
        try ready(homeAnchor, "Home still shows its original loaded page-two wallpaper")
        let restoredHomeFrame = homeAnchor.frame
        XCTAssertEqual(restoredHomeFrame.midY, initialHomeFrame.midY, accuracy: 6)
        XCTAssertEqual(restoredHomeFrame.midX, initialHomeFrame.midX, accuracy: 3)
        attach("search-return-home-grid", in: app)
        let afterHome = try verify("home")
        try tap(favorite, "leave results for Favorites")
        try visible(id("favorites.screen", in: app), "Favorites before returning to Search")
        let afterFavorites = try verify("favorites")
        attachJSON("search-return-geometry", ["before": rect(before), "home": rect(afterHome),
                                             "favorites": rect(afterFavorites), "id": "qa0713",
                                             "requests": initialRequests, "homeFeedBefore": rect(initialHomeFrame),
                                             "homeFeedAfter": rect(restoredHomeFrame)])

        try tap(app.buttons["collection.back"].firstMatch, "explicitly leave the results")
        try ready(entry.buttons["search.history.nature"].firstMatch, "entry still has the submitted term")
        XCTAssertFalse(title.exists, "Only the explicit back action closes the result session")
    }

    func testHomeGridAndSortCapsuleMoveBeforeRelease() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-home.showsPurity": "NO", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-feed-continuity",
                                          "--qibi-test-home-pager", "--qibi-test-home-motion"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let latest = sort("latest", in: app)
        try selected(latest, "begin on Latest")
        try ready(feed.buttons["wallpaper.qa0200"].firstMatch, "warm grid")
        let material = try assertNativeSortGlass(in: app)
        let proof = app.staticTexts["home.motionProof"].firstMatch
        try visible(proof, "debug-only live geometry readout")
        let x = app.coordinate(withNormalizedOffset: CGVector(dx: 0.67, dy: 0.53))
        let y = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.53))
        x.press(forDuration: 0.07, thenDragTo: y, withVelocity: .slow, thenHoldForDuration: 0.34)
        try expect("The test sampled the rail and the grid while the finger was still down") {
            proof.label.contains(";target=")
        }
        let entries = proof.label.split(separator: ";").compactMap { token -> (String, Int)? in
            let pair = token.split(separator: "=")
            guard pair.count == 2, let value = Int(pair[1]) else { return nil }
            return (String(pair[0]), value)
        }
        let stats = Dictionary(uniqueKeysWithValues: entries)
        XCTAssertGreaterThanOrEqual(stats["rail"] ?? 0, 2, "The actual capsule center moved in multiple pan callbacks: \(stats)")
        XCTAssertGreaterThanOrEqual(stats["track"] ?? 0, 2, "The laid-out grid moved in multiple geometry samples: \(stats)")
        XCTAssertGreaterThan(stats["rx"] ?? 0, 3)
        XCTAssertGreaterThan(stats["gx"] ?? 0, 17)
        XCTAssertEqual(stats["origin"], 1)
        XCTAssertEqual(stats["target"], stats["origin"], "Short held drag should settle back")
        try selected(latest, "the drag did not commit a sort change")
        XCTAssertFalse(app.buttons["detail.back"].firstMatch.exists)
        attachJSON("home-motion-geometry", ["source": "simulator-while-touch-active", "samples": stats,
                                            "nativeMaterialBefore": material,
                                            "nativeMaterialAfter": try assertNativeSortGlass(in: app)])
        attach("home-motion-restored", in: app)
    }

    func testHomeWarmSwipesKeepBothFeedsAndViewports() throws {
        let app = launch(preferences: ["-home.showsPurity": "NO", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-feed-continuity", "--qibi-test-home-pager"])
        let latest = sort("latest", in: app), hot = sort("popular", in: app)
        try ready(latest, "latest sort control")
        if !latest.isSelected { try tap(latest, "start with Latest") }
        let scroll = app.scrollViews["home.wallpaperScroll"].firstMatch
        try ready(scroll.buttons["wallpaper.qa0200"].firstMatch, "Latest's first response")
        let firstID = "qa0213", secondID = "qa0613"
        func card(_ id: String) -> XCUIElement { scroll.buttons["wallpaper.\(id)"].firstMatch }
        func swipe(left: Bool) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.89 : 0.11, dy: 0.54))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.11 : 0.89, dy: 0.54))
            start.press(forDuration: 0.03, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.06)
        }
        try scrollToNewFixtureCard(firstID, in: scroll, reason: "scroll Latest to page two")
        let firstY = card(firstID).frame.midY
        attach("home-pager-latest-before", in: app)
        swipe(left: true)
        try selected(hot, "swipe to Hot")
        try ready(card("qa0600"), "Hot has its own response")
        try scrollToNewFixtureCard(secondID, in: scroll, reason: "scroll Hot independently")
        let secondY = card(secondID).frame.midY
        attach("home-pager-hot-before", in: app)
        // The fixture changes its whole dataset on any repeated page-one request.
        // Do not tap, scroll or refresh to recover the previously visible card.
        swipe(left: false)
        try selected(latest, "swipe back to Latest")
        try ready(card(firstID), "same Latest card without another vertical gesture")
        XCTAssertEqual(card(firstID).frame.midY, firstY, accuracy: 4)
        attach("home-pager-latest-return", in: app)
        swipe(left: true)
        try selected(hot, "revisit Hot")
        try ready(card(secondID), "same Hot card without another vertical gesture")
        XCTAssertEqual(card(secondID).frame.midY, secondY, accuracy: 4)
        XCTAssertFalse(app.buttons["detail.back"].firstMatch.exists)
        attach("home-pager-hot-return", in: app)
    }

    func testPublicRandomKeepsScrollingAcrossSeedDrift() throws {
        let app = launch(preferences: ["-discover.sort": "random", "-home.showsPurity": "NO", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-feed-continuity"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try ready(feed.buttons["wallpaper.qa0200"].firstMatch, "first random page")
        attach("random-seed-drift-first", in: app)
        try scrollToNewFixtureCard("qa0213", in: feed, reason: "second random page with changed seed")
        attach("random-seed-drift-second", in: app)
        try scrollToNewFixtureCard("qa0224", in: feed, reason: "third random page after two different seeds")
        XCTAssertFalse(feed.staticTexts["服务器响应异常，请稍后重试。"].exists)
        attach("random-seed-drift-third", in: app)
    }

    func testAuthorizedSketchyRandomKeepsScrolling() throws {
        try verifyAuthorizedRandom(purity: "sketchyOnly", base: 3000, tier: "Sketchy", label: "random-sketchy-third-page")
    }

    func testAuthorizedAdultRandomKeepsScrolling() throws {
        try verifyAuthorizedRandom(purity: "nsfw", base: 4000, tier: "NSFW", label: "random-adult-third-page")
    }

    private func verifyAuthorizedRandom(purity: String, base: Int, tier: String, label: String) throws {
        let app = launch(preferences: ["-discover.sort": "random", "-discover.purity": purity,
                                      "-home.showsPurity": "YES", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-authorized-preview"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let first = feed.buttons["wallpaper.qa\(base)"].firstMatch
        try ready(first, "first authorized random page of \(tier)")
        try selected(sort("random", in: app), "random sorting")
        try selected(app.buttons["home.purity.\(purity)"].firstMatch, "only \(tier) is requested")
        XCTAssertFalse(app.buttons["home.purity.sfw"].firstMatch.isSelected)
        XCTAssertTrue(first.label.contains(tier))
        try scrollToNewFixtureCard("qa\(base + 13)", in: feed, reason: "second authorized page with a new seed")
        let third = "qa\(base + 24)"
        try scrollToNewFixtureCard(third, in: feed, reason: "third authorized page after another changed seed")
        XCTAssertTrue(feed.buttons["wallpaper.\(third)"].firstMatch.label.contains(tier))
        XCTAssertFalse(feed.staticTexts["服务器响应异常，请稍后重试。"].exists)
        XCTAssertFalse(app.buttons["detail.back"].firstMatch.exists)
        attach(label, in: app)
    }

    func testReturningFromSearchKeepsTheSameHomePageAndViewport() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-home.showsPurity": "NO", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-feed-continuity"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try ready(feed.buttons["wallpaper.qa0200"].firstMatch, "initial Home list")
        let anchorID = "qa0213"
        try scrollToNewFixtureCard(anchorID, in: feed, reason: "Home page two before opening search")
        let anchor = feed.buttons["wallpaper.\(anchorID)"].firstMatch
        let before = anchor.frame
        attach("home-feed-before-search", in: app)

        try tap(searchTab(in: app), "independent native search tab")
        let entry = app.scrollViews["search.screen"].firstMatch
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "submit popular nature search")
        let results = app.scrollViews["collection.screen"].firstMatch
        try ready(results.buttons["wallpaper.qa0500"].firstMatch, "first nature result page")
        try scrollToNewFixtureCard("qa0513", in: results, reason: "browse into the second search result page")
        attach("search-feed-browsed", in: app)

        try tap(tab(.home, in: app), "return directly from results to Home")
        // A second page-one request would yield qa08xx instead, including on later pages.
        // Never scroll here to make the assertion pass; the prior content must still be visible.
        try ready(anchor, "the same Home page-two card without any new scroll or reload")
        let after = anchor.frame
        XCTAssertEqual(after.midY, before.midY, accuracy: 24)
        XCTAssertEqual(after.midX, before.midX, accuracy: 4)
        attach("home-feed-after-search", in: app)
        attachJSON("home-feed-return-geometry", ["source": "offline-simulator-fixture", "id": anchorID,
                                                "before": rect(before), "after": rect(after)])
    }

    private func scrollToNewFixtureCard(_ id: String, in scroll: XCUIElement, reason: String) throws {
        try ready(scroll, "scroll container for \(reason)")
        let target = scroll.buttons["wallpaper.\(id)"].firstMatch
        let app = XCUIApplication()
        // Swipe in the space between the two columns, not inside a NavigationLink.
        // Element swipeUp on this scroll hierarchy opened a card on the first attempt.
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.29))
        for _ in 0..<5 {
            if target.exists && target.isHittable { return }
            let reverse = target.exists && target.frame.midY < scroll.frame.minY + 40
            let start = reverse ? upper : lower
            let end = reverse ? lower : upper
            start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.09)
        }
        try ready(target, reason)
    }

    func testHomeSortDragsStartingOnCardsNeverOpenDetail() throws {
        // The NSArgumentDomain overrides AppStorage writes. Do not force a
        // mutable sort with a -discover.sort launch argument in this test.
        let app = launch(preferences: ["-home.showsPurity": "NO", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation"])
        let latest = sort("latest", in: app)
        try ready(latest, "initial sorting control")
        if !latest.isSelected { try tap(latest, "set Latest through the rail") }
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let leading = feed.buttons["wallpaper.qa0000"].firstMatch
        let trailing = feed.buttons["wallpaper.qa0001"].firstMatch
        let back = app.buttons["detail.back"].firstMatch
        try ready(leading, "start on the visible left image, not the gutter")
        try ready(trailing, "start on the visible right image, not the gutter")
        try selected(sort("latest", in: app), "initial Latest")

        func drag(on card: XCUIElement, fractionX: CGFloat = 0.5, fractionY: CGFloat = 0.5,
                  dx: CGFloat, dy: CGFloat, velocity: XCUIGestureVelocity = .fast) {
            let start = card.coordinate(withNormalizedOffset: CGVector(dx: fractionX, dy: fractionY))
            start.press(forDuration: 0.015, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                        withVelocity: velocity, thenHoldForDuration: 0.03)
        }
        drag(on: trailing, fractionX: 0.8, dx: -app.frame.width * 0.55, dy: 3)
        try selected(sort("popular", in: app), "drag left on a card switches to Hot")
        XCTAssertFalse(back.exists, "A left drag must not open detail")
        try ready(leading, "newly selected feed still has hittable cards")
        attach("home-touch-after-left", in: app)

        drag(on: leading, fractionX: 0.2, dx: app.frame.width * 0.55, dy: -3)
        try selected(sort("latest", in: app), "drag right on a card switches back to Latest")
        XCTAssertFalse(back.exists, "A right drag must not open detail")
        try ready(trailing, "second switch still remains in Home")
        attach("home-touch-after-right", in: app)

        // Cross the tap tolerance without reaching the sort change threshold.
        drag(on: trailing, dx: -18, dy: 1, velocity: .slow)
        XCTAssertFalse(back.exists, "An incomplete swipe also must not activate a card")
        try selected(sort("latest", in: app), "short movement does not select a sort")

        let verticalStart = leading.frame.minY
        drag(on: leading, fractionY: 0.86, dx: 13, dy: -122)
        try expect("a predominantly vertical drag still scrolls wallpapers") {
            leading.exists && leading.frame.minY < verticalStart - 25
        }
        XCTAssertFalse(back.exists, "A vertical drag must not open detail")
        try selected(sort("latest", in: app), "vertical movement leaves the sort alone")

        // A normal press and release on a currently hittable card is still a tap.
        let card = feed.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wallpaper.")).allElementsBoundByIndex
            .first { $0.isHittable && $0.frame.midY > app.frame.height * 0.24 && $0.frame.midY < app.frame.height * 0.78 }
        let tapped = try XCTUnwrap(card, "Need a visible card to prove immediate tap remains enabled")
        try tap(tapped, "plain tap on a wallpaper after scrolling")
        try ready(back, "plain tap opens one detail")
        attach("home-touch-detail-from-tap", in: app)
    }

    func testAuthorizedSensitiveDetailsUseTheStandardPreviewLoading() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-discover.purity": "all", "-home.showsPurity": "NO"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-authorized-preview"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        let loader = id("detail.previewLoading", in: app)
        let gallery = app.scrollViews["detail.galleryScroll"].firstMatch
        let save = app.buttons["detail.save"].firstMatch
        let unavailable = app.staticTexts["暂时无法预览壁纸"].firstMatch
        let back = app.buttons["detail.back"].firstMatch
        let zoom = app.buttons["detail.zoom"].firstMatch
        try tap(feed.buttons["wallpaper.qa0000"].firstMatch, "open safe fixture for the standard loader")
        try visible(loader, "safe preview loading")
        let safeFrame = loader.frame
        XCTAssertEqual(loader.label, "正在加载高清预览…")
        attach("preview-auth-sfw-reference", in: app)
        try tap(back, "return from the safe preview")
        for (cardID, tier) in [("qa8001", "sketchy"), ("qa8002", "nsfw"), ("qa8003", "denied")] {
            try tap(feed.buttons["wallpaper.\(cardID)"].firstMatch, "open labeled offline \(tier) fixture")
            try visible(loader, "ordinary loader during original-site detail verification", timeout: 10)
            XCTAssertEqual(loader.label, "正在加载高清预览…")
            XCTAssertEqual(loader.frame.width, safeFrame.width, accuracy: 2)
            XCTAssertEqual(loader.frame.height, safeFrame.height, accuracy: 2)
            XCTAssertFalse(gallery.exists, "No image or related preview may start before verification")
            XCTAssertFalse(save.exists, "No save action before verification")
            XCTAssertFalse(app.staticTexts["壁纸预览已隐藏"].firstMatch.exists)
            if tier == "denied" {
                try visible(unavailable, "response with unsupported purity stays unavailable", timeout: 30)
                XCTAssertFalse(loader.exists)
                XCTAssertFalse(gallery.exists)
                XCTAssertFalse(save.exists)
                try ready(app.buttons["detail.retryVerification"].firstMatch, "real failure offers retry")
                attach("preview-auth-denied", in: app)
            } else {
                attach("preview-auth-\(tier)-pending", in: app)
                try visible(zoom, "the verified preview eventually displays the synthetic image", timeout: 30)
                XCTAssertFalse(loader.exists)
            }
            try tap(back, "return from \(tier) preview")
        }
    }

    func testHDPreviewShowsThumbnailAndDownloadPercent() throws {
        let app = launch(preferences: ["-discover.sort": "latest", "-appearance": "1"],
                         extraArguments: ["--qibi-test-presentation", "--qibi-test-preview-progress"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try tap(feed.buttons["wallpaper.qa0000"].firstMatch, "open the synthetic wallpaper with a finite HD download")
        let loading = id("detail.previewLoading", in: app)
        let thumbnail = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "detail.previewThumbnail", "壁纸缩略图")).firstMatch
        let hd = id("detail.preview", in: app)
        try expect("The actual thumbnail remains available with 26% HD progress") {
            loading.exists && loading.value as? String == "26%" && thumbnail.exists
        }
        let relatedHint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "正在查找相似壁纸")).firstMatch
        XCTAssertFalse(relatedHint.exists, "Do not show a first-page related lookup hint while the response is delayed")
        let loadingFrame = loading.frame
        let screen = app.frame
        let thumbnailFrame = thumbnail.frame.intersection(screen)
        let loadingShot = XCUIScreen.main.screenshot()
        attach("preview-progress-loading", screenshot: loadingShot)
        XCTAssertFalse(hd.exists, "HD must not replace the thumbnail before download completion")
        XCTAssertGreaterThan(thumbnailFrame.width, screen.width * 0.7)
        XCTAssertGreaterThan(thumbnailFrame.height, screen.height * 0.4)
        XCTAssertGreaterThan(loadingFrame.width, 0)
        XCTAssertGreaterThan(loadingFrame.height, 0)
        XCTAssertLessThanOrEqual(loadingFrame.width, min(200, thumbnailFrame.width * 0.65), "No wide progress strip")
        XCTAssertLessThanOrEqual(loadingFrame.height, 100, "The percent overlay must stay compact")
        XCTAssertEqual(loadingFrame.midX, thumbnailFrame.midX, accuracy: 12)
        XCTAssertEqual(loadingFrame.midY, thumbnailFrame.midY, accuracy: 28)
        try expect("The thumbnail stays in place as the HD percentage advances to 78%") {
            loading.exists && loading.value as? String == "78%" && thumbnail.exists
        }
        try visible(hd, "completed synthetic HD preview", timeout: 20)
        try expect("The HD frame clears both the thumbnail and the percent overlay") {
            !thumbnail.exists && !loading.exists
        }
        let readyShot = XCUIScreen.main.screenshot()
        attach("preview-progress-ready", screenshot: readyShot)

        // Synthetic qa0000 bands are warm; its HD fixture is blue. Sample away from chrome
        // and the center overlay, to distinguish a real thumbnail from just its AX label.
        let pixelLocation = CGPoint(x: 0.28, y: 0.35)
        let warm = try previewPixel(in: loadingShot, normalized: pixelLocation)
        let cool = try previewPixel(in: readyShot, normalized: pixelLocation)
        XCTAssertGreaterThan(warm.red - warm.blue, 20, "The loading screenshot contains the actual fixture thumbnail")
        XCTAssertGreaterThan(cool.blue - cool.red, 70, "The HD frame visually replaced the low-resolution thumbnail")

        try tap(app.buttons["detail.relatedHandle"].firstMatch, "open the silently loaded related shelf")
        try visible(app.buttons["detail.related.qa0100"].firstMatch, "the background lookup still returns results", timeout: 30)
        XCTAssertFalse(relatedHint.exists)
    }

    private func previewPixel(in screenshot: XCUIScreenshot, normalized point: CGPoint) throws -> (red: Int, blue: Int) {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let rect = CGRect(x: (CGFloat(image.width) * point.x).rounded(.down),
                          y: (CGFloat(image.height) * point.y).rounded(.down), width: 1, height: 1)
        let sample = try XCTUnwrap(image.cropping(to: rect))
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (Int(pixel[0]), Int(pixel[2]))
    }

    func testSlowPreviewCanScrollToRelatedWithoutLoadingBarAndKeepsActionsAligned() throws {
        let app = launch(extraArguments: ["--qibi-test-presentation", "--qibi-test-hold-original"])
        let feed = app.scrollViews["home.wallpaperScroll"].firstMatch
        try tap(feed.buttons["wallpaper.qa0000"].firstMatch, "fixture wallpaper with a pending original")
        let loading = id("detail.previewLoading", in: app)
        try visible(loading, "compact loading state while original is pending")
        XCTAssertGreaterThan(loading.frame.width, 0)
        XCTAssertLessThanOrEqual(loading.frame.width, min(280, app.frame.width - 24))
        XCTAssertFalse(app.buttons["detail.zoom"].firstMatch.exists, "The original has not loaded")
        attach("detail-slow-preview-before", in: app)

        let gallery = app.scrollViews["detail.galleryScroll"].firstMatch
        try ready(gallery, "wallpaper and related gallery")
        gallery.swipeUp(velocity: .fast)
        try ready(app.buttons["detail.related.qa0100"].firstMatch, "first related card after an upward swipe")
        try expect("No preview loading strip stays above the related grid") { !loading.exists }
        attach("detail-slow-preview-related", in: app)
        gallery.swipeDown(velocity: .fast)
        try visible(loading, "the unchanged loading state returns to the preview")
        attach("detail-slow-preview-return", in: app)

        let more = app.buttons["detail.more"].firstMatch
        try tap(more, "open more actions")
        let report = app.buttons["detail.report"].firstMatch
        let block = app.buttons["detail.block"].firstMatch
        try ready(report, "report row")
        try ready(block, "block row")
        let reportFrame = report.frame, blockFrame = block.frame
        XCTAssertEqual(reportFrame.minX, blockFrame.minX, accuracy: 1)
        XCTAssertEqual(reportFrame.width, blockFrame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(reportFrame.height, 43)
        XCTAssertGreaterThanOrEqual(blockFrame.height, 43)
        XCTAssertLessThan(reportFrame.midY, blockFrame.midY)
        attach("detail-slow-preview-aligned-actions", in: app)
        try tap(report, "open report confirmation without sending a report")
        try tap(app.alerts.buttons["取消"].firstMatch, "cancel report")
        try tap(more, "reopen more actions")
        try tap(block, "open block confirmation without blocking")
        try tap(app.alerts.buttons["取消"].firstMatch, "cancel block")
    }

    func testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed() async throws {
        let app = launch()
        let card = try await liveCardWithRelatedResults(in: app)
        try tap(card, "open a public SFW wallpaper with verified similar results")
        let back = app.buttons["detail.back"].firstMatch
        let info = app.buttons["detail.info"].firstMatch
        try ready(back, "preview back")
        try visible(id("detail.metadata", in: app), "resolution and file size")
        try ready(info, "information control")
        try ready(id("detail.more", in: app), "more control")
        try ready(app.buttons["detail.save"].firstMatch, "original save control (do not request Photos access)")
        try ready(app.buttons["detail.favorite"].firstMatch, "local favorite control")
        XCTAssertFalse(tab(.home, in: app).isHittable, "The immersive view has no usable root dock")
        let zoom = app.buttons["detail.zoom"].firstMatch
        try visible(zoom, "loaded wallpaper framing control", timeout: 40)
        try ready(app.buttons["detail.relatedHandle"].firstMatch, "similar wallpapers handle")
        attach("detail-immersive-wallpaper", in: app)

        app.swipeUp()
        let related = id("detail.related", in: app)
        try visible(related, "similar wallpapers shelf")
        let relatedCard = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier MATCHES %@", "detail[.]related[.][a-zA-Z0-9]{6}")).firstMatch
        try visible(relatedCard, "non-empty real similar wallpaper cards", timeout: 35)
        try ready(relatedCard, "similar wallpaper card reachable after the upward swipe")
        XCTAssertFalse(zoom.isHittable, "The up-swipe exposes the shelf instead of the hero controls")
        attach("detail-related-wallpapers", in: app)
        let gallery = app.scrollViews["detail.galleryScroll"].firstMatch
        for _ in 0..<12 {
            if (Int(related.value as? String ?? "") ?? 0) > 24 { break }
            gallery.swipeUp(velocity: .fast)
        }
        try expect("The real similar-wallpaper shelf loads beyond the first API page", timeout: 40) {
            (Int(related.value as? String ?? "") ?? 0) > 24
        }
        attach("detail-related-second-page", in: app)

        let panel = id("detail.infoPanel", in: app)
        try tap(info, "open information popover")
        try visible(panel, "information popover")
        attach("detail-information-panel", in: app)
        try tap(info, "close the anchored information popover")
        try expect("Information popover closes") { !panel.exists }
        try tap(id("detail.more", in: app), "open wallpaper actions")
        let report = app.buttons["detail.report"].firstMatch
        let block = app.buttons["detail.block"].firstMatch
        try ready(report, "report in the real more menu")
        try ready(block, "local block in the real more menu")
        attach("detail-report-block-menu", in: app)
        // Verify the destructive operation remains behind confirmation. Never send a report.
        try tap(block, "request local block")
        let confirm = app.alerts.firstMatch
        try visible(confirm, "local block confirmation")
        try tap(confirm.buttons["取消"].firstMatch, "cancel without blocking or removing favorites")
        try tap(back, "return from wallpaper detail")
        try ready(app.buttons["home.togglePurity"].firstMatch, "returned home feed")
        try selected(tab(.home, in: app), "returned home tab")
    }

    func testNavigationKeepsThreeDestinationsAndSeparateSearch() throws {
        let app = launch(extraArguments: ["--qibi-test-presentation"])
        let home = tab(.home, in: app)
        let favorites = tab(.favorites, in: app)
        let settings = tab(.settings, in: app)
        try requireFullDock(in: app)
        try selected(home, "initial home tab")
        XCTAssertLessThan(home.frame.midX, favorites.frame.midX)
        XCTAssertLessThan(favorites.frame.midX, settings.frame.midX)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "navigation.tab.1", "发现")).firstMatch.exists, "Discover must not appear in either dock")
        let fallback = app.scrollViews["navigation.menuRail"].firstMatch.exists
        attach("navigation-three-tabs", in: app)
        if fallback {
            try tap(favorites, "compatibility Favorites tab")
        } else {
            // Move the native selected lens directly to Favorites, without a fallback tap.
            let center = CGVector(dx: 0.5, dy: 0.5)
            home.coordinate(withNormalizedOffset: center).press(forDuration: 0.45,
                thenDragTo: favorites.coordinate(withNormalizedOffset: center), withVelocity: .slow,
                thenHoldForDuration: 0.20)
        }
        try selected(favorites, "Favorites is selected")
        try visible(id("favorites.screen", in: app), "local favorites screen")
        attach("navigation-favorites", in: app)
        try tap(settings, "settings tab remains available")
        try visible(id("settings.appearance", in: app), "unchanged Settings appearance control")
        try selected(settings, "settings tab is selected")
        try tap(home, "return to Home")
        try ready(app.scrollViews["home.wallpaperScroll"].firstMatch, "home grid")
        try tap(searchTab(in: app), "independent search button")
        let entry = app.scrollViews["search.screen"].firstMatch
        try tap(entry.buttons["search.suggestion.nature"].firstMatch, "search for nature")
        try checkCollection("“nature” 的搜索结果", in: app)
        try visible(app.scrollViews["collection.screen"].buttons["wallpaper.qa0000"].firstMatch,
                    "search grid still loads wallpapers")
        attach("navigation-search-results", in: app)
        if fallback {
            try returnFromCollection(in: app)
            try tap(app.buttons["search.close"].firstMatch, "close compatibility search")
        } else {
            try tap(home, "return directly from native search results")
        }
        try selected(home, "restored home tab after search")
        try requireFullDock(in: app)
    }

    func testFavoritesSaveAllUsesCenteredAlertAndWritesThreeRatings() throws {
        let app = launch(preferences: ["-appearance": "2"], extraArguments: [
            "--qibi-test-presentation", "--qibi-test-favorites-batch", "--qibi-test-authorized-preview",
        ])
        try tap(tab(.favorites, in: app), "Favorites with all three authorized ratings")
        for wallpaper in ["qa0002", "qa8001", "qa8002"] {
            try visible(app.buttons["wallpaper.\(wallpaper)"].firstMatch, "authorized favorite \(wallpaper)")
        }
        let download = app.buttons["favorites.saveAll"].firstMatch
        let alert = app.alerts.firstMatch
        let completed = app.staticTexts["已保存 3 张到相册。"].firstMatch
        try tap(download, "batch download")
        try visible(alert.staticTexts["保存到相册"].firstMatch, "native alert title")
        try visible(alert.staticTexts["你有 3 张收藏壁纸，要保存到相册吗？"].firstMatch, "all three eligible favorites")
        let cancel = alert.buttons["取消"].firstMatch
        let save = alert.buttons["保存"].firstMatch
        try ready(cancel, "cancel button in the alert")
        try ready(save, "save button in the alert")
        XCTAssertLessThan(cancel.frame.midX, save.frame.midX)
        XCTAssertEqual(cancel.frame.midY, save.frame.midY, accuracy: 6)
        XCTAssertLessThan(abs(cancel.frame.midY - app.frame.midY), app.frame.height * 0.22,
                          "Use a centered modal alert, not a bottom action sheet")
        attach("favorites-save-confirmation", in: app)
        try tap(cancel, "cancel the first confirmation")
        try expect("Cancelling closes the alert without starting a write") { !alert.exists }
        XCTAssertFalse(id("favorites.saveStatus", in: app).exists)
        try tap(download, "reopen batch confirmation")
        try tap(save, "save all three originals in one action")
        // Only an acknowledged PhotoKit write advances each item in the real batch.
        try visible(completed, "three successful Photos writes", timeout: 90)
        attach("favorites-save-complete", in: app)
    }

    func testFavoritesSaveKeepsLocalInfoAndExcludesLockedRatings() throws {
        let app = launch(preferences: ["-appearance": "2"], extraArguments: [
            "--qibi-test-presentation", "--qibi-test-favorites-batch",
        ])
        try tap(tab(.favorites, in: app), "Favorites without restricted access")
        try visible(app.buttons["wallpaper.qa0002"].firstMatch, "visible public favorite")
        XCTAssertFalse(app.buttons["wallpaper.qa8001"].exists)
        XCTAssertFalse(app.buttons["wallpaper.qa8002"].exists)
        try tap(app.buttons["favorites.localInfo"].firstMatch, "unchanged upper-left local info")
        try visible(app.staticTexts["收藏仅保存在此设备上。栖壁不会将收藏上传或同步到 iCloud。"].firstMatch,
                    "unchanged local favorites information")
        attach("favorites-local-info-preserved", in: app)
        try tap(app.navigationBars.buttons["完成"].firstMatch, "close the local favorites sheet")
        try tap(app.buttons["favorites.saveAll"].firstMatch, "download available favorites")
        let alert = app.alerts.firstMatch
        try visible(alert.staticTexts["你有 1 张收藏壁纸，要保存到相册吗？"].firstMatch, "exclude two inaccessible favorites")
        attach("favorites-save-guest", in: app)
        try tap(alert.buttons["取消"].firstMatch, "dismiss without writing")
        XCTAssertFalse(id("favorites.saveStatus", in: app).exists)
    }

    func testSettingsTabShowsAppearanceAndReturnsHome() throws {
        let app = launch()
        let settings = tab(.settings, in: app)
        try tap(settings, "settings tab")
        try visible(id("settings.appearance", in: app), "settings appearance control")
        try selected(settings, "settings tab")
        try ready(searchTab(in: app), "settings search tab")
        let home = tab(.home, in: app)
        try tap(home, "return from settings")
        try selected(home, "restored home tab")
    }

    private func requireFullDock(in app: XCUIApplication) throws {
        for item in DockTab.allCases { try ready(tab(item, in: app), "persistent bottom tab \(item.label)") }
        try ready(searchTab(in: app), "persistent independent search button")
    }

    private func launch(preferences: [String: String] = [:], extraArguments: [String] = []) -> XCUIApplication {
        // Never collect a global AX tree or relaunch the app as failure diagnostics.
        continueAfterFailure = false
        let app = XCUIApplication()
        // Do not override category/direction/expansion unless the test requests it.
        let defaults = ["-AppleLanguages": "(zh-Hans)", "-AppleLocale": "zh_Hans_CN",
                        "-discover.purity": "sfw"]
        app.launchArguments = defaults.merging(preferences) { _, requested in requested }
            .sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] } + extraArguments
        app.launch()
        return app
    }

    private func flatten(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
        [node] + node.children.flatMap { flatten($0) }
    }

    private func categoryControls(in node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
        if node.elementType == .switch { return [node] }
        return node.children.flatMap { categoryControls(in: $0) }
    }

    private func tapCategorySwitch(_ row: XCUIElement) throws {
        // The row's semantic AX frame spans label + empty space + UISwitch;
        // a midpoint tap can hit the empty gap instead of the native control.
        let native = row.switches.firstMatch
        try tap(native.exists ? native : row, "native category switch")
    }

    private func assertSwitches(_ controls: [XCUIElement], _ expected: [Bool]) throws {
        try expect("Category switches compose and preserve at least one selection") {
            controls.map { ($0.value as? String) == "1" } == expected
        }
    }

    private func rect(_ frame: CGRect) -> [String: Double] {
        ["x": Double(frame.minX), "y": Double(frame.minY),
         "width": Double(frame.width), "height": Double(frame.height)]
    }

    private func attachJSON(_ name: String, _ value: [String: Any]) {
        do {
            let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
                                           uniformTypeIdentifier: "public.json")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        } catch { XCTFail("Cannot attach \(name): \(error)") }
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

    /// Pick a real card from the actual feed. A public like: search sometimes returns
    /// only the starting wallpaper; that is a valid empty shelf but cannot verify tiles.
    private func liveCardWithRelatedResults(in app: XCUIApplication) async throws -> XCUIElement {
        let cards = wallpapers(in: app)
        try visible(cards.firstMatch, "live public SFW sample", timeout: 35)
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpCookieStorage = nil
        sessionConfig.urlCredentialStorage = nil
        sessionConfig.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }
        var checked = Set<String>()
        for pass in 0...1 {
            for card in cards.allElementsBoundByIndex.prefix(16) {
                guard checked.count < 7, card.exists, card.isHittable else { continue }
                let raw = card.identifier
                guard raw.range(of: "^wallpaper\\.[a-z0-9]{6}$", options: .regularExpression) != nil,
                      checked.insert(raw).inserted else { continue }
                let sourceID = String(raw.dropFirst("wallpaper.".count))
                var url = URLComponents()
                url.scheme = "https"; url.host = "wallhaven.cc"; url.path = "/api/v1/search"
                url.queryItems = [("categories", "111"), ("purity", "100"), ("sorting", "favorites"),
                                  ("order", "desc"), ("page", "1"), ("q", "like:\(sourceID)")]
                    .map { URLQueryItem(name: $0.0, value: $0.1) }
                guard let address = url.url else { throw MissingUI.contract }
                var request = URLRequest(url: address)
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue("Qibi/1.3.4 (Unofficial Wallhaven client)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 2_000_000,
                      let document = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let hits = document["data"] as? [[String: Any]] else {
                    XCTFail("Cannot verify live public similar-wallpaper prerequisite")
                    throw MissingUI.contract
                }
                let meta = document["meta"] as? [String: Any]
                if (meta?["last_page"] as? Int ?? 0) > 1,
                   hits.contains(where: { ($0["purity"] as? String) == "sfw" && ($0["id"] as? String).map { $0 != sourceID } == true }) {
                    attachJSON("detail-live-query-prerequisite", ["sourceID": sourceID, "sorting": "favorites",
                                                                  "total": meta?["total"] as? Int ?? 0,
                                                                  "lastPage": meta?["last_page"] as? Int ?? 0])
                    return app.buttons[raw].firstMatch
                }
            }
            if pass == 0 && checked.count < 7 { app.swipeUp(velocity: .slow) }
        }
        XCTFail("No sampled visible public card has a non-self SFW related wallpaper (checked \(checked.count))")
        throw MissingUI.contract
    }

    private func tab(_ tab: DockTab, in app: XCUIApplication) -> XCUIElement {
        let identifier = "navigation.tab.\(tab.rawValue)"
        let dock = app.scrollViews["navigation.menuRail"].firstMatch
        if dock.exists { return dock.buttons[identifier].firstMatch }
        return app.tabBars.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                        identifier, tab.label)).firstMatch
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

    private func assertNativeSortGlass(in app: XCUIApplication) throws -> String {
        let rail = app.scrollViews["home.sortMenu"].firstMatch
        try visible(rail, "persistent native sort-glass rail")
        try expect("Selection uses one actual UIKit Liquid Glass capsule, not a painted CALayer") {
            let value = rail.value as? String ?? ""
            return value.contains("view=UIVisualEffectView;") && value.contains("native=1;") &&
                value.contains("corners=capsule;") && value.contains("surfaces=1;") && value.contains("solid=0")
        }
        return rail.value as? String ?? ""
    }

    private func attach(_ name: String, in app: XCUIApplication) {
        // XCUIScreen avoids the app-wide AX lookup performed by app.screenshot().
        attach(name, screenshot: XCUIScreen.main.screenshot())
    }

    private func attach(_ name: String, screenshot: XCUIScreenshot) {
        let shot = XCTAttachment(screenshot: screenshot)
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
