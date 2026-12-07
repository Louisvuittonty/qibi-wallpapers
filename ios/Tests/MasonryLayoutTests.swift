import XCTest
import Foundation
@testable import Qibi

final class MasonryLayoutTests: XCTestCase {
    func testEmptyInputHasZeroHeightAndNoPlacements() {
        let plan = MasonryLayout.plan(items: [], containerWidth: 390, columnCount: 2)
        XCTAssertEqual(plan.columns.count, 2)
        XCTAssertTrue(plan.columns.allSatisfy(\.isEmpty))
        XCTAssertEqual(plan.placements, [])
        XCTAssertEqual(plan.columnHeights, [0, 0])
        XCTAssertEqual(plan.height, 0)
        XCTAssertGreaterThan(plan.columnWidth, 0)
    }

    func testActualDimensionsAndMissingDimensionsAreHandled() {
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 1080, height: 1920), 0.5625)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 1920, height: 1080), 16.0 / 9.0)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 1, height: 100_000), 0.45)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 100_000, height: 1), 2)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 0, height: 1920), 1)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: 1080, height: 0), 1)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: -1, height: 1920), 1)
        XCTAssertEqual(MasonryLayout.aspectRatio(width: Int.max, height: Int.max), 1)
    }

    func testVariableHeightsUseAvailableWidthNotFixedCardRatio() {
        let plan = makePlan(ratios: [0.5, 1, 2], width: 406)
        XCTAssertEqual(plan.columnWidth, 200)
        XCTAssertEqual(plan.spacing, 6)
        XCTAssertEqual(plan.placements.map(\.height), [400, 200, 100])
        XCTAssertEqual(plan.columnWidth * 2 + plan.spacing, 406)
    }

    func testAlwaysAppendsToShortestColumnWithDeterministicLeftTieBreak() {
        let plan = makePlan(ratios: [1, 0.5, 2, 1, 0.5, 1], width: 406)
        XCTAssertEqual(plan.placements.map(\.column), [0, 1, 0, 0, 1, 0])
        XCTAssertEqual(plan.placements.map(\.y), [0, 0, 206, 312, 406, 518])
        XCTAssertEqual(plan.columnHeights, [718, 806])
        XCTAssertEqual(plan.height, 806)
        let tied = makePlan(ratios: Array(repeating: 1, count: 6), width: 406)
        XCTAssertEqual(tied.placements.map(\.column), [0, 1, 0, 1, 0, 1])
    }

    func testEveryAssignmentUsesTheRunningShortestColumnAcrossTwoThroughFiveColumns() {
        let items = makeItems(ratios: (0..<120).map { Double(($0 * 13 % 29) + 1) / 10 })
        for count in 2...5 {
            let plan = MasonryLayout.plan(items: items, containerWidth: 1000, columnCount: count)
            var runningHeights = Array(repeating: 0.0, count: count)
            for placement in plan.placements {
                let expected = runningHeights.enumerated().min {
                    $0.element == $1.element ? $0.offset < $1.offset : $0.element < $1.element
                }!.offset
                XCTAssertEqual(placement.column, expected)
                let expectedY = runningHeights[expected] == 0 ? 0 : runningHeights[expected] + plan.spacing
                XCTAssertEqual(placement.y, expectedY, accuracy: 0.000_001)
                runningHeights[expected] = placement.y + placement.height
            }
            XCTAssertEqual(plan.columnHeights, runningHeights)
        }
    }

    func testEverySourceItemAppearsExactlyOnceAndKeepsOrderWithinItsColumn() {
        let items = makeItems(ratios: (0..<101).map { Double(($0 % 17) + 1) / 8 })
        let plan = MasonryLayout.plan(items: items, containerWidth: 1024, columnCount: 4)
        XCTAssertEqual(plan.placements.map(\.id), items.map(\.id))
        XCTAssertEqual(plan.placements.map(\.index), Array(items.indices))
        XCTAssertEqual(Set(plan.placements.map(\.id)).count, items.count)
        for column in plan.columns {
            XCTAssertEqual(column.map(\.index), column.map(\.index).sorted())
        }
    }

    func testRepeatedPlanningIsDeterministicForAllSupportedColumnCounts() {
        let items = makeItems(ratios: [0.45, 2, 1, 0.8, 1.7, 0.6, 1.3, 2, 0.5])
        for count in 2...5 {
            let first = MasonryLayout.plan(items: items, containerWidth: 1000, columnCount: count)
            for _ in 0..<5 {
                XCTAssertEqual(first, MasonryLayout.plan(items: items, containerWidth: 1000,
                                                         columnCount: count))
            }
        }
    }

    func testAppendingNeverMovesOrResizesAnyExistingPlacement() {
        let items = makeItems(ratios: (0..<80).map { Double(($0 * 7 % 23) + 1) / 10 })
        for count in 2...5 {
            for prefixCount in [0, 1, 2, 7, 24, 48, 79] {
                let before = MasonryLayout.plan(items: Array(items.prefix(prefixCount)),
                                                containerWidth: 1000, columnCount: count)
                let after = MasonryLayout.plan(items: items, containerWidth: 1000, columnCount: count)
                XCTAssertEqual(before.placements, Array(after.placements.prefix(prefixCount)))
                for column in before.columns.indices {
                    XCTAssertEqual(before.columns[column],
                                   Array(after.columns[column].prefix(before.columns[column].count)))
                }
            }
        }
    }

    func testColumnsHaveExactGapsNoOverlapsAndNoTrailingGap() {
        let plan = makePlan(ratios: [0.45, 2, 0.6, 1.7, 0.8, 1, 0.75, 1.3], width: 768,
                            columns: 3)
        for (index, column) in plan.columns.enumerated() {
            XCTAssertEqual(column.first?.y, 0)
            for pair in zip(column, column.dropFirst()) {
                XCTAssertEqual(pair.1.y - (pair.0.y + pair.0.height), plan.spacing, accuracy: 0.000_001)
                XCTAssertGreaterThan(pair.1.y, pair.0.y + pair.0.height)
            }
            if let last = column.last {
                XCTAssertEqual(plan.columnHeights[index], last.y + last.height)
            }
        }
        XCTAssertEqual(plan.height, plan.columnHeights.max())
        XCTAssertEqual(plan.columnWidth * 3 + plan.spacing * 2, 768, accuracy: 0.000_001)
    }

    func testExtremeRatiosCannotProduceZeroInfiniteOrExcessivelyTallCards() {
        let ratios: [Double] = [0, -1, .nan, .infinity, -.infinity,
                                .leastNonzeroMagnitude, .greatestFiniteMagnitude, 0.01, 1000]
        let plan = makePlan(ratios: ratios, width: 406)
        for placement in plan.placements {
            XCTAssertTrue(placement.height.isFinite)
            XCTAssertTrue(placement.width.isFinite)
            XCTAssertTrue(placement.y.isFinite)
            XCTAssertGreaterThan(placement.height, 0)
            XCTAssertGreaterThan(placement.width, 0)
            XCTAssertGreaterThanOrEqual(placement.height, placement.width / 2)
            XCTAssertLessThanOrEqual(placement.height, placement.width / 0.45)
        }
        XCTAssertEqual(MasonryLayout.clampedAspectRatio(.nan), 1)
        XCTAssertEqual(MasonryLayout.clampedAspectRatio(.infinity), 1)
        XCTAssertEqual(MasonryLayout.clampedAspectRatio(.leastNonzeroMagnitude), 0.45)
        XCTAssertEqual(MasonryLayout.clampedAspectRatio(.greatestFiniteMagnitude), 2)
    }

    func testInvalidWidthsSpacingsAndColumnCountsStillProduceFinitePositiveFrames() {
        for width: Double in [0, -10, .nan, .infinity, .leastNonzeroMagnitude,
                               .greatestFiniteMagnitude, 1, 320] {
            for spacing: Double in [-1, 0, 6, .nan, .infinity, .greatestFiniteMagnitude] {
                for count in [-1, 0, 1, 2, 5, Int.max] {
                    let plan = MasonryLayout.plan(items: makeItems(ratios: [0.001, 1, 1000]),
                                                 containerWidth: width, columnCount: count, spacing: spacing)
                    XCTAssertTrue(plan.height.isFinite)
                    XCTAssertGreaterThan(plan.columnWidth, 0)
                    XCTAssertTrue(plan.columnWidth.isFinite)
                    XCTAssertGreaterThanOrEqual(plan.spacing, 0)
                    XCTAssertTrue(plan.spacing.isFinite)
                    XCTAssertEqual(plan.placements.count, 3)
                    XCTAssertTrue(plan.placements.allSatisfy { $0.height > 0 && $0.height.isFinite })
                }
            }
        }
    }

    func testPhoneAndAdaptiveTabletColumnCounts() {
        for width: Double in [320, 390, 430, 852, 1024] {
            XCTAssertEqual(MasonryLayout.columnCount(containerWidth: width, isTablet: false), 2)
        }
        XCTAssertEqual(MasonryLayout.columnCount(containerWidth: 400, isTablet: true), 3)
        XCTAssertEqual(MasonryLayout.columnCount(containerWidth: 768, isTablet: true), 3)
        XCTAssertEqual(MasonryLayout.columnCount(containerWidth: 1024, isTablet: true), 4)
        XCTAssertEqual(MasonryLayout.columnCount(containerWidth: 1366, isTablet: true), 5)
        XCTAssertEqual(MasonryLayout.columnCount(containerWidth: .nan, isTablet: true), 3)
    }

    private func makeItems(ratios: [Double]) -> [MasonryLayout.Item] {
        ratios.enumerated().map { MasonryLayout.Item(id: "wallpaper-\($0.offset)", aspectRatio: $0.element) }
    }

    private func makePlan(ratios: [Double], width: Double, columns: Int = 2) -> MasonryLayout.Plan {
        MasonryLayout.plan(items: makeItems(ratios: ratios), containerWidth: width, columnCount: columns)
    }
}
