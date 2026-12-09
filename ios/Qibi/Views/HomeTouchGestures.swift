import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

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

    private func isWithinTapSlop(_ touch: UITouch) -> Bool {
        guard let origin else { return false }
        let point = touch.location(in: touch.window)
        let x = point.x - origin.x, y = point.y - origin.y
        return x * x + y * y < Self.maximumTravelSquared
    }
}
