import SwiftUI
import UIKit

/// Let the system scroll view move the already-laid-out pages. Neither a
/// finger-move callback nor a sort change rebuilds the outgoing masonry grid.
@MainActor
struct HomePagingSurface<Content: View>: View {
    @Binding private var selection: FeedKind
    @State private var position: FeedKind?
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let draw: (FeedKind, CGSize) -> Content

    init(selection: Binding<FeedKind>, @ViewBuilder draw: @escaping (FeedKind, CGSize) -> Content) {
        _selection = selection
        _position = State(initialValue: selection.wrappedValue)
        self.draw = draw
    }

    var body: some View {
        GeometryReader { viewport in
            let size = viewport.size
            if size.width > 0, size.height > 0 {
                trackingPhase(
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(FeedKind.allCases, id: \.self) { kind in
                                draw(kind, size)
                                    .frame(width: size.width, height: size.height)
                                    .accessibilityHidden(kind != selection)
                                    .allowsHitTesting(kind == selection)
                                    .id(kind)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $position, anchor: .center)
                    .onChange(of: position) { _, value in
                        if !moving { settle(at: value) }
                    }
                    .onChange(of: selection) { _, value in
                        guard position != value else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { position = value }
                    }
                )
            }
        }
    }

    @ViewBuilder private func trackingPhase<V: View>(_ content: V) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                let isMoving = phase != .idle
                if moving != isMoving { moving = isMoving }
                if !isMoving { settle(at: position) }
            }
        } else {
            content
        }
    }

    private func settle(at value: FeedKind?) {
        if let value, value != selection { selection = value }
    }
}

/// Keep the inset-relative vertical position even if switching root tabs causes
/// SwiftUI to recreate a page. For a normal swipe the six scroll views stay mounted.
@MainActor
struct HomeViewportBookmark: UIViewRepresentable {
    let page: HomeFeedPage

    func makeUIView(context: Context) -> Marker { Marker(page: page) }
    func updateUIView(_ uiView: Marker, context: Context) { uiView.connect() }
    static func dismantleUIView(_ uiView: Marker, coordinator: ()) { uiView.disconnect() }

    final class Marker: UIView {
        private weak var page: HomeFeedPage?
        private weak var scroll: UIScrollView?
        private var offsetObserver: NSKeyValueObservation?
        private var sizeObserver: NSKeyValueObservation?
        private var pendingOffset: CGFloat?
        private var restoreScheduled = false

        init(page: HomeFeedPage) {
            self.page = page
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { disconnect() } else { connect() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            connect()
        }

        func connect() {
            guard window != nil else { return }
            var parent = superview
            while let candidate = parent, !(candidate is UIScrollView) { parent = candidate.superview }
            guard let target = parent as? UIScrollView, let page, target !== scroll else {
                scheduleRestore()
                return
            }
            disconnect()
            scroll = target
            pendingOffset = page.verticalOffset > 1 ? page.verticalOffset : nil
            offsetObserver = target.observe(\.contentOffset) { [weak self] _, _ in self?.remember() }
            if pendingOffset != nil {
                sizeObserver = target.observe(\.contentSize) { [weak self] _, _ in self?.scheduleRestore() }
                scheduleRestore()
            }
        }

        func disconnect() {
            offsetObserver?.invalidate()
            sizeObserver?.invalidate()
            offsetObserver = nil
            sizeObserver = nil
            pendingOffset = nil
            scroll = nil
        }

        private func remember() {
            guard pendingOffset == nil, let scroll, scroll.contentSize.height > 0,
                  let page, page.feed.pageRevision > 0 else { return }
            page.verticalOffset = max(0, scroll.contentOffset.y + scroll.adjustedContentInset.top)
        }

        private func scheduleRestore() {
            guard pendingOffset != nil, !restoreScheduled else { return }
            restoreScheduled = true
            DispatchQueue.main.async { [weak self] in self?.restore() }
        }

        private func restore() {
            restoreScheduled = false
            guard let y = pendingOffset, let scroll, scroll.bounds.height > 0,
                  scroll.contentSize.height > 0 else { return }
            let top = -scroll.adjustedContentInset.top
            let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            let target = min(top + y, max(top, bottom))
            pendingOffset = nil
            sizeObserver?.invalidate()
            sizeObserver = nil
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
            remember()
        }
    }
}
