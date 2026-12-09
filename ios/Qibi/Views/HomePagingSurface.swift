import SwiftUI
import UIKit

/// A fixed viewport over a strip of independently scrolling feeds. Only the
/// strip's translation changes during a touch; there is no horizontal scroll
/// view competing with the inner scroll views or relocating their hit regions.
@MainActor
struct HomePagingSurface<Content: View>: View {
    @Binding private var selection: FeedKind
    @State private var position: CGFloat
    @State private var dragOrigin: Int?
    @GestureState private var legacyDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let draw: (FeedKind, CGSize) -> Content
    private let sorts = FeedKind.allCases

    init(selection: Binding<FeedKind>, @ViewBuilder draw: @escaping (FeedKind, CGSize) -> Content) {
        _selection = selection
        _position = State(initialValue: CGFloat(FeedKind.allCases.firstIndex(of: selection.wrappedValue) ?? 0))
        self.draw = draw
    }

    var body: some View {
        GeometryReader { viewport in
            let size = viewport.size
            if size.width > 0, size.height > 0 {
                gestures(
                    Color.clear.overlay(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ForEach(sorts, id: \.self) { sort in
                                draw(sort, size)
                                    .frame(width: size.width, height: size.height)
                                    .accessibilityHidden(sort != selection)
                                    .allowsHitTesting(sort == selection)
                            }
                        }
                        .frame(width: size.width * CGFloat(sorts.count), height: size.height)
                        .offset(x: -position * size.width)
                    }
                    .contentShape(Rectangle()),
                    width: size.width
                )
            }
        }
        .onChange(of: selection) { _, kind in
            let index = sorts.firstIndex(of: kind) ?? 0
            guard position != CGFloat(index) || dragOrigin != nil else { return }
            dragOrigin = nil
            animate(to: index)
        }
    }

    @ViewBuilder private func gestures<V: View>(_ content: V, width: CGFloat) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(HomeGridPan(slide: { update($0, width: width) },
                                        finish: { finish($0, prediction: $1, width: width) },
                                        cancel: snapBack))
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 18, coordinateSpace: .global)
                .updating($legacyDragging) { _, active, _ in active = true }
                .onChanged { value in
                    let d = value.translation
                    if dragOrigin != nil || abs(d.width) > abs(d.height) * 1.65 {
                        update(d.width, width: width)
                    }
                }
                .onEnded { value in
                    guard dragOrigin != nil else { return }
                    finish(value.translation.width, prediction: value.predictedEndTranslation.width, width: width)
                })
                .onChange(of: legacyDragging) { _, active in
                    // A system gesture can cancel without delivering onEnded.
                    if !active { DispatchQueue.main.async { if !legacyDragging { snapBack() } } }
                }
        }
    }

    private func update(_ travel: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let index = dragOrigin ?? sorts.firstIndex(of: selection) ?? 0
        dragOrigin = index
        guard !reduceMotion else { return }
        let lower = max(0, index - 1), upper = min(sorts.count - 1, index + 1)
        let target = CGFloat(index) - travel / width
        let clamped = min(CGFloat(upper), max(CGFloat(lower), target))
        // A small elastic response at either end, without exposing another page.
        position = clamped + (target - clamped) * 0.12
    }

    private func finish(_ travel: CGFloat, prediction: CGFloat, width: CGFloat) {
        guard let index = dragOrigin else { return }
        dragOrigin = nil
        var target = index
        if abs(travel) >= max(36, width * 0.22) ||
            (abs(travel) >= 24 && travel * prediction > 0 && abs(prediction) >= width * 0.34) {
            target = min(sorts.count - 1, max(0, index + (travel < 0 ? 1 : -1)))
        }
        // Update selection and the target transform in one animation transaction.
        animate(to: target)
    }

    private func snapBack() {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        animate(to: sorts.firstIndex(of: selection) ?? 0)
    }

    private func animate(to index: Int) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.31, dampingFraction: 0.9)) {
            position = CGFloat(index)
            selection = sorts[index]
        }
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
