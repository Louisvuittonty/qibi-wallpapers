import SwiftUI
import UIKit

/// One system segmented surface. UIKit owns the lens, its touch tracking and
/// the selected accessibility trait. The outer scroll only reveals overflow.
@MainActor
struct HomeSegmentRail: View {
    let titles: [String]
    let selection: Int?
    let railID: String
    let controlID: String
    let label: String
    var minimumSegmentWidth: CGFloat = 44
    var horizontalTitlePadding: CGFloat = 12
    var minimumRailHeight: CGFloat = 44
    /// Return false when the app cannot accept a selection, e.g. a locked segment.
    let select: (Int) -> Bool

    @ScaledMetric(relativeTo: .footnote) private var textSize: CGFloat = 13

    var body: some View {
        let font = UIFont.systemFont(ofSize: textSize, weight: .semibold)
        let minimumWidths = titles.map { title in
            max(minimumSegmentWidth, ceil((title as NSString).size(withAttributes: [.font: font]).width) + horizontalTitlePadding)
        }
        GeometryReader { geometry in
            let requiredWidth = minimumWidths.reduce(0, +)
            let spareWidth = max(0, geometry.size.width - requiredWidth) / CGFloat(max(1, titles.count))
            let widths = minimumWidths.map { $0 + spareWidth }
            track(widths: widths, width: max(requiredWidth, geometry.size.width), font: font)
        }
        .frame(height: max(minimumRailHeight, ceil(textSize * 1.45) + 14))
    }

    private func track(widths: [CGFloat], width: CGFloat, font: UIFont) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                NativeHomeSegments(titles: titles, selection: selection, widths: widths,
                                   font: font, identifier: controlID, label: label, select: select)
                    .frame(width: width)
                    // UIKit segments are not SwiftUI scroll targets. These invisible
                    // equal-to-segment spans reveal the current selection on relaunch.
                    .background(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(widths.indices, id: \.self) { index in
                                Color.clear.frame(width: widths[index], height: 1).id(index)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
            }
            .scrollClipDisabled(false)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier(railID)
            .onAppear { reveal(selection, with: proxy) }
            .onChange(of: selection) { _, value in reveal(value, with: proxy) }
        }
    }

    private func reveal(_ index: Int?, with proxy: ScrollViewProxy) {
        if let index { proxy.scrollTo(index, anchor: .center) }
    }
}

@MainActor
private struct NativeHomeSegments: UIViewRepresentable {
    let titles: [String]
    let selection: Int?
    let widths: [CGFloat]
    let font: UIFont
    let identifier: String
    let label: String
    let select: (Int) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(rail: self) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: titles)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.rail
        coordinator.rail = self
        control.accessibilityIdentifier = identifier
        control.accessibilityLabel = label
        for index in titles.indices where control.titleForSegment(at: index) != titles[index] {
            control.setTitle(titles[index], forSegmentAt: index)
        }
        if !coordinator.configured || previous.font != font {
            control.setTitleTextAttributes([.font: font], for: .normal)
            control.setTitleTextAttributes([.font: font], for: .selected)
        }
        if !coordinator.configured || previous.widths != widths {
            for index in widths.indices { control.setWidth(widths[index], forSegmentAt: index) }
        }
        coordinator.configured = true
        let selectedIndex = selection ?? UISegmentedControl.noSegment
        // Don't fight the stock control while the user is dragging the lens.
        if !control.isTracking && control.selectedSegmentIndex != selectedIndex {
            control.selectedSegmentIndex = selectedIndex
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var rail: NativeHomeSegments
        var configured = false
        init(rail: NativeHomeSegments) { self.rail = rail }

        @objc func changed(_ sender: UISegmentedControl) {
            let index = sender.selectedSegmentIndex
            guard rail.titles.indices.contains(index) else { return }
            if !rail.select(index) {
                sender.selectedSegmentIndex = rail.selection ?? UISegmentedControl.noSegment
            }
        }
    }
}
