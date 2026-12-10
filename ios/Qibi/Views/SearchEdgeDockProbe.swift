#if DEBUG && targetEnvironment(simulator)
import UIKit

/// Observes the actual field and edge pan, not a SwiftUI visibility flag.
/// Installed only by the simulator's search-return test.
@MainActor
final class SearchEdgeDockProbe: NSObject {
    private static var sequence = 0
    private(set) static var last = "none"
    private weak var window: UIWindow?
    private weak var edge: UIGestureRecognizer?
    private weak var transition: (any UIViewControllerTransitionCoordinator)?
    private var displayLink: CADisplayLink?
    private var started: CFTimeInterval = 0
    private var held = 0
    private var fieldFrames = 0
    private var firstProgress = -1
    private var maxWidth = 0

    init(window: UIWindow, transition: any UIViewControllerTransitionCoordinator, edge: UIGestureRecognizer?) {
        self.window = window
        self.transition = transition
        self.edge = edge
    }

    func start() {
        started = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(sample(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    func finish(cancelled: Bool) {
        stopSampling()
        Self.sequence += 1
        Self.last = "\(cancelled ? "cancelled" : "completed");id=\(Self.sequence);held=\(held);field=\(fieldFrames);first=\(firstProgress);width=\(maxWidth)"
        print("SearchEdgeDock: \(Self.last)")
    }

    private func stopSampling() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func sample(_ link: CADisplayLink) {
        guard let transition, let window, let edge, link.timestamp - started < 10 else {
            stopSampling()
            return
        }
        guard transition.isInteractive, edge.state == .began || edge.state == .changed else { return }
        let width = window.bounds.width
        guard width > 0 else { return }
        let distance = (edge as? UIPanGestureRecognizer)?.translation(in: window).x ?? 0
        let progress = max(transition.percentComplete, distance / width)
        guard (0.025...0.96).contains(progress) else { return }
        held += 1
        if let field = Self.visibleField(in: window, window: window) {
            fieldFrames += 1
            if firstProgress < 0 { firstProgress = Int((progress * 100).rounded()) }
            maxWidth = max(maxWidth, Int(field.width.rounded()))
        }
    }

    private static func visibleField(in view: UIView, window: UIWindow, opacity: Float = 1) -> CGRect? {
        guard !view.isHidden, !view.bounds.isEmpty else { return nil }
        let alpha = opacity * (view.layer.presentation()?.opacity ?? Float(view.alpha))
        guard alpha > 0.45 else { return nil }
        if let field = view as? UISearchTextField, !field.isFirstResponder {
            let rect: CGRect
            if let layer = field.layer.presentation(), let target = window.layer.presentation() {
                rect = layer.convert(layer.bounds, to: target)
            } else {
                rect = field.convert(field.bounds, to: window)
            }
            let onscreen = rect.intersection(window.bounds)
            if !onscreen.isNull, onscreen.width >= window.bounds.width * 0.48,
               onscreen.height >= 22, onscreen.midY > window.bounds.height * 0.80 {
                return onscreen
            }
        }
        for child in view.subviews.reversed() {
            if let result = visibleField(in: child, window: window, opacity: alpha) { return result }
        }
        return nil
    }
}
#endif
