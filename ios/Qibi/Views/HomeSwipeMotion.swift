import SwiftUI
import UIKit

/// Observed only by the final grid translation. The UIKit rail receives the
/// same samples directly, with no preference propagation or host sizing per frame.
@MainActor
@Observable
final class HomeSwipeMotion {
    private(set) var position: CGFloat?
    @ObservationIgnored private weak var rail: HomeSortRailController?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var settle: Settle?
    @ObservationIgnored private var drag: (index: Int, position: CGFloat)?
    #if DEBUG && targetEnvironment(simulator)
    private(set) var proofSummary = "waiting"
    @ObservationIgnored private var trackX: CGFloat?
    @ObservationIgnored private var trackOrigin: CGFloat?
    @ObservationIgnored private var trackTravel: CGFloat = 0
    @ObservationIgnored private var railTravel: CGFloat = 0
    @ObservationIgnored private var trackCount = 0
    @ObservationIgnored private var railCount = 0
    #endif

    private struct Settle {
        let from: CGFloat
        let to: CGFloat
        let start: CFTimeInterval
        let duration: CFTimeInterval
        let complete: () -> Void
    }

    var isMoving: Bool { isTracking || settle != nil }
    var isTracking: Bool { drag != nil }
    var dragIndex: Int? { drag?.index }

    func connect(_ rail: HomeSortRailController) { self.rail = rail }

    // Deliberately untracked for representable updates (and hit-test guards).
    func currentPosition(fallback index: Int) -> CGFloat { _position ?? CGFloat(index) }

    func beginIfNeeded(at index: Int) -> (index: Int, position: CGFloat) {
        if let drag { return drag }
        // A fast second swipe begins from the previous swipe's intended sort,
        // not the stale one still committed while the first swipe settles.
        let intendedIndex = settle.map { Int($0.to) } ?? index
        stopAnimation()
        let start = (index: intendedIndex, position: currentPosition(fallback: index))
        drag = start
        #if DEBUG && targetEnvironment(simulator)
        trackOrigin = trackX
        trackTravel = 0
        railTravel = 0
        trackCount = 0
        railCount = 0
        #endif
        return start
    }

    func follow(_ value: CGFloat) {
        apply(value)
    }

    func finish(at index: Int, immediately: Bool, complete: @escaping () -> Void = {}) {
        #if DEBUG && targetEnvironment(simulator)
        if let drag, PresentationFixture.exercisesHomeMotion {
            proofSummary = "rail=\(railCount);track=\(trackCount);rx=\(Int(railTravel));gx=\(Int(trackTravel));origin=\(drag.index);target=\(index)"
        }
        #endif
        stopAnimation()
        drag = nil
        let to = CGFloat(index)
        guard !immediately, let from = position, abs(from - to) > 0.001 else {
            apply(to)
            complete()
            return
        }
        settle = Settle(from: from, to: to, start: CACurrentMediaTime(),
                        duration: 0.18 + min(1.0, Double(abs(from - to))) * 0.13,
                        complete: complete)
        let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
        self.link = link
        link.add(to: .main, forMode: .common)
    }

    func reset(to index: Int) { finish(at: index, immediately: true) }

    private func apply(_ value: CGFloat) {
        if position != value {
            // The display link is the sole easing function. SwiftUI and UIKit
            // must not apply their own unrelated implicit animations.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { position = value }
        }
        rail?.show(progress: value)
    }

    private func stopAnimation() {
        link?.invalidate()
        link = nil
        settle = nil
    }

    @MainActor private final class Ticker: NSObject {
        weak var motion: HomeSwipeMotion?
        init(_ motion: HomeSwipeMotion) { self.motion = motion }
        @objc func tick(_ link: CADisplayLink) {
            if let motion { motion.step(at: link.targetTimestamp) } else { link.invalidate() }
        }
    }

    private func step(at timestamp: CFTimeInterval) {
        guard let settle else { return }
        let t = max(0, min(1, (timestamp - settle.start) / settle.duration))
        let remaining = 1 - t
        apply(settle.to + (settle.from - settle.to) * CGFloat(remaining * remaining * remaining))
        if t == 1 {
            stopAnimation()
            settle.complete()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    func observeRail(previousX: CGFloat?, currentX: CGFloat) {
        guard isTracking, let previousX, abs(currentX - previousX) > 0.1 else { return }
        railCount += 1
        railTravel += abs(currentX - previousX)
    }

    func observeTrack(globalX: CGFloat, width: CGFloat) {
        defer { trackX = globalX }
        guard isTracking, width > 0, let trackX, abs(globalX - trackX) > 0.1 else { return }
        if trackOrigin == nil { trackOrigin = trackX }
        trackTravel = max(trackTravel, abs(globalX - (trackOrigin ?? trackX)))
        trackCount += 1
    }
    #endif
}
