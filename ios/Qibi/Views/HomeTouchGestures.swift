import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Directions are decided before the gesture begins, so its horizontal pan
/// can win without stealing vertical scrolling or a stationary long press.
@available(iOS 18.0, *)
@MainActor
struct HomeGridPan: UIGestureRecognizerRepresentable {
    let slide: (CGFloat) -> Void
    let finish: (CGFloat, CGFloat) -> Void
    let cancel: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> HomeGridPanRecognizer {
        let recognizer = HomeGridPanRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = true
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: HomeGridPanRecognizer, context: Context) {
        let window = recognizer.view?.window
        let movement = recognizer.translation(in: window)
        switch recognizer.state {
        case .began, .changed:
            slide(movement.x)
        case .ended:
            let velocity = recognizer.velocity(in: window).x
            finish(movement.x, movement.x + velocity * 0.15)
        case .cancelled, .failed:
            cancel()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let recognizer = recognizer as? HomeGridPanRecognizer else { return false }
            let window = recognizer.view?.window
            let travel = recognizer.translation(in: window)
            let direction = abs(travel.x) + abs(travel.y) > 0.5 ? travel : recognizer.velocity(in: window)
            return abs(direction.x) > abs(direction.y) * 1.65
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Let the direction check decide before the surrounding scroll view
            // begins. Do not override system edge gestures or context menus.
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}

@MainActor
final class HomeGridPanRecognizer: UIPanGestureRecognizer { }

@available(iOS 18.0, *)
@MainActor
struct HomeCardTap: UIGestureRecognizerRepresentable {
    let activate: () -> Void

    func makeUIGestureRecognizer(context: Context) -> HomeCardTapRecognizer {
        let recognizer = HomeCardTapRecognizer()
        recognizer.cancelsTouchesInView = false
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: HomeCardTapRecognizer, context: Context) {
        if recognizer.state == .recognized { activate() }
    }
}

/// Only a stationary, short touch can activate a card. Movement is tracked
/// in window coordinates: neither an animating grid nor a return to the
/// starting point can turn a swipe into a tap.
@MainActor
final class HomeCardTapRecognizer: UITapGestureRecognizer {
    private var origin: CGPoint?
    private var beganAt: TimeInterval = 0
    private static let maximumTravelSquared: CGFloat = 100
    private static let maximumDuration: TimeInterval = 0.38

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, origin == nil, let touch = touches.first else {
            state = .failed
            return
        }
        origin = touch.location(in: touch.window)
        beganAt = touch.timestamp
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.allSatisfy(isWithinTapSlop) else { state = .failed; return }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.allSatisfy({ isWithinTapSlop($0) && $0.timestamp - beganAt <= Self.maximumDuration }) else {
            state = .failed
            return
        }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        origin = nil
        beganAt = 0
        super.reset()
    }

    override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is HomeGridPanRecognizer || super.shouldRequireFailure(of: otherGestureRecognizer)
    }

    private func isWithinTapSlop(_ touch: UITouch) -> Bool {
        guard let origin else { return false }
        let point = touch.location(in: touch.window)
        let x = point.x - origin.x, y = point.y - origin.y
        return x * x + y * y < Self.maximumTravelSquared
    }
}
