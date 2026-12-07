import Foundation

/// Pure, order-preserving masonry planning. Image loading never participates in layout.
/// Replanning an appended feed at the same width leaves every existing placement intact.
enum MasonryLayout {
    static let minimumAspectRatio = 0.45
    static let maximumAspectRatio = 2.0
    static let defaultSpacing = 6.0

    struct Item: Equatable, Sendable {
        let id: String
        /// Width / height, not height / width.
        let aspectRatio: Double
    }

    struct Placement: Identifiable, Equatable, Sendable {
        let id: String
        let index: Int
        let column: Int
        let width: Double
        let height: Double
        let y: Double
    }

    struct Plan: Equatable, Sendable {
        let columns: [[Placement]]
        let columnWidth: Double
        let columnHeights: [Double]
        let spacing: Double
        let height: Double

        /// Source order, useful for testing and accessibility, not the visual column order.
        var placements: [Placement] {
            columns.flatMap { $0 }.sorted { $0.index < $1.index }
        }
    }

    static func aspectRatio(width: Int, height: Int) -> Double {
        guard width > 0, height > 0 else { return 1 }
        return clampedAspectRatio(Double(width) / Double(height))
    }

    static func clampedAspectRatio(_ ratio: Double) -> Double {
        guard ratio.isFinite, ratio > 0 else { return 1 }
        return min(maximumAspectRatio, max(minimumAspectRatio, ratio))
    }

    /// Phones stay two-column, including landscape. iPad windows adapt from three to five.
    static func columnCount(containerWidth: Double, isTablet: Bool) -> Int {
        guard isTablet else { return 2 }
        let width = normalizedWidth(containerWidth)
        return min(5, max(3, Int((width + defaultSpacing) / 220)))
    }

    static func plan(items: [Item], containerWidth: Double, columnCount: Int,
                     spacing: Double = defaultSpacing) -> Plan {
        let count = min(5, max(1, columnCount))
        let width = normalizedWidth(containerWidth)
        // Defensive bounds also keep tiny/invalid container measurements nonnegative.
        let requestedSpacing = spacing.isFinite ? max(0, spacing) : defaultSpacing
        let gap = min(requestedSpacing, width / Double(count) / 2)
        let columnWidth = (width - Double(count - 1) * gap) / Double(count)
        var columns = Array(repeating: [Placement](), count: count)
        var heights = Array(repeating: 0.0, count: count)

        for (index, item) in items.enumerated() {
            var shortest = 0
            for column in 1..<count where heights[column] < heights[shortest] {
                shortest = column
            }
            // Strict comparison above resolves ties left-to-right, deterministically.
            let y = columns[shortest].isEmpty ? 0 : heights[shortest] + gap
            let height = columnWidth / clampedAspectRatio(item.aspectRatio)
            let placement = Placement(id: item.id, index: index, column: shortest,
                                      width: columnWidth, height: height, y: y)
            columns[shortest].append(placement)
            heights[shortest] = y + height
        }

        return Plan(columns: columns, columnWidth: columnWidth, columnHeights: heights,
                    spacing: gap, height: heights.max() ?? 0)
    }

    private static func normalizedWidth(_ width: Double) -> Double {
        guard width.isFinite, width > 0 else { return 1 }
        // Far beyond any supported display; prevents overflow for malformed input.
        return min(100_000, max(1, width))
    }
}
