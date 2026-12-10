import SwiftUI
import UIKit

/// A search result is a real NavigationStack destination. Hiding its system
/// toolbar for the shared Qibi header must not disable UIKit's interactive pop.
/// The bridge is scoped to that one destination and restores the prior delegate
/// on exit; it does not replace gestures on Home, root tabs, or pushed details.
@MainActor
struct SearchInteractiveBack: UIViewControllerRepresentable {
    var isActive: Bool

    func makeUIViewController(context: Context) -> Marker { Marker() }
    func updateUIViewController(_ controller: Marker, context: Context) {
        controller.isActive = isActive
        controller.connectWhenReady()
    }
    static func dismantleUIViewController(_ controller: Marker, coordinator: ()) {
        controller.disconnect()
    }

    final class Marker: UIViewController, UIGestureRecognizerDelegate {
        var isActive = false
        private weak var navigation: UINavigationController?
        private weak var destination: UIViewController?
        private weak var recognizer: UIGestureRecognizer?
        private weak var previousDelegate: (any UIGestureRecognizerDelegate)?
        private var previousEnabled = true
        private var scheduled = false

        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { disconnect() } else { connectWhenReady() }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            connectWhenReady()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // An interactive pop calls this at the START. Do not turn off its
            // recognizer mid-drag; a cancelled transition must remain usable.
            if let transition = navigation?.transitionCoordinator ?? transitionCoordinator {
                transition.animate(alongsideTransition: nil) { [weak self] context in
                    if context.isCancelled { self?.connectWhenReady() }
                    else { self?.disconnect() }
                }
            } else {
                disconnect()
            }
        }

        func connectWhenReady() {
            guard isActive else { disconnect(); return }
            connect()
            guard recognizer == nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.connect()
            }
        }

        private func connect() {
            guard isActive, isViewLoaded, view.window != nil,
                  let nav = navigationController, nav.transitionCoordinator == nil,
                  nav.viewControllers.count > 1,
                  let gesture = nav.interactivePopGestureRecognizer else { return }
            var owner: UIViewController = self
            while let parent = owner.parent, parent !== nav { owner = parent }
            guard nav.topViewController === owner else { return }
            if recognizer === gesture, gesture.delegate === self { return }
            disconnect()
            navigation = nav
            destination = owner
            recognizer = gesture
            previousDelegate = gesture.delegate
            previousEnabled = gesture.isEnabled
            gesture.delegate = self
            gesture.isEnabled = true
        }

        func disconnect() {
            guard let gesture = recognizer else { return }
            if gesture.delegate === self {
                gesture.delegate = previousDelegate
                // Tearing down a SwiftUI branch must not cancel an in-flight
                // system transition. UIKit finishes that recognizer itself.
                if gesture.state != .began && gesture.state != .changed {
                    gesture.isEnabled = previousEnabled
                }
            }
            recognizer = nil
            navigation = nil
            destination = nil
            previousDelegate = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isActive, let nav = navigation, let destination,
                  view.window != nil, nav.viewControllers.count > 1,
                  nav.topViewController === destination, nav.transitionCoordinator == nil else { return false }
            // Preserve UIKit's own begin veto (including any navigation policy)
            // after narrowing the bridge to this active search destination.
            return previousDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldRecognizeSimultaneouslyWith: other) ?? false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldRequireFailureOf: other) ?? false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldBeRequiredToFailBy: other) ?? false
        }
    }
}
