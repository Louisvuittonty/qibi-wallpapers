import SwiftUI
import UIKit

/// Restore the saved offset after a root remount, without replacing it with a
/// temporary zero or starting pagination merely because a footer reappeared.
@MainActor
struct FeedViewportBookmark: UIViewRepresentable {
    let position: FeedViewportPosition
    let feed: FeedStore
    var isActive = true
    var onUserScroll: (() -> Void)? = nil

    func makeUIView(context: Context) -> Marker { Marker(position: position, feed: feed) }
    func updateUIView(_ marker: Marker, context: Context) {
        marker.update(active: isActive, onUserScroll: onUserScroll)
    }
    static func dismantleUIView(_ marker: Marker, coordinator: ()) { marker.disconnect() }

    final class Marker: UIView {
        private let position: FeedViewportPosition
        private weak var feed: FeedStore?
        private weak var scroll: UIScrollView?
        private var offsetObserver: NSKeyValueObservation?
        private var sizeObserver: NSKeyValueObservation?
        private var pendingOffset: CGFloat?
        private var restoreScheduled = false
        private var active = false
        private var onUserScroll: (() -> Void)?

        init(position: FeedViewportPosition, feed: FeedStore) {
            self.position = position
            self.feed = feed
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { nil }

        func update(active: Bool, onUserScroll: (() -> Void)?) {
            self.onUserScroll = onUserScroll
            if self.active != active {
                if !active { disconnect() }
                self.active = active
            }
            connect()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { disconnect() } else { connect() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            connect()
        }

        private func connect() {
            guard active, window != nil else { return }
            var parent = superview
            while let candidate = parent, !(candidate is UIScrollView) { parent = candidate.superview }
            guard let target = parent as? UIScrollView, target !== scroll else {
                scheduleRestore()
                return
            }
            disconnect()
            scroll = target
            pendingOffset = position.offset > 1 ? position.offset : nil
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
            guard active, let scroll, scroll.contentSize.height > 0,
                  let feed, feed.pageRevision > 0 else { return }
            if pendingOffset != nil {
                guard scroll.isDragging else { return }
                // An intentional drag always takes over an unreachable restore.
                finishRestoring()
            }
            position.offset = max(0, scroll.contentOffset.y + scroll.adjustedContentInset.top)
            position.width = scroll.bounds.width
            guard scroll.isDragging, let action = onUserScroll else { return }
            onUserScroll = nil
            // Avoid changing the SwiftUI footer during a UIKit layout callback.
            DispatchQueue.main.async { [weak self] in
                if self?.active == true { action() }
            }
        }

        private func scheduleRestore() {
            guard pendingOffset != nil, !restoreScheduled else { return }
            restoreScheduled = true
            DispatchQueue.main.async { [weak self] in self?.restore() }
        }

        private func restore() {
            restoreScheduled = false
            guard active, let y = pendingOffset, let scroll, scroll.bounds.height > 0,
                  scroll.contentSize.height > 0 else { return }
            let top = -scroll.adjustedContentInset.top
            let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            let sameWidth = position.width <= 0 || abs(position.width - scroll.bounds.width) < 1
            // SwiftUI can first report a short placeholder extent on remount.
            // Wait for the cached grid before clamping an offset at the same width.
            guard !sameWidth || top + y <= bottom + 1 else { return }
            finishRestoring()
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(top + y, bottom)), animated: false)
            remember()
        }

        private func finishRestoring() {
            pendingOffset = nil
            sizeObserver?.invalidate()
            sizeObserver = nil
        }
    }
}
