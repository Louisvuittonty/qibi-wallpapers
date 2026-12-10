import SwiftUI
import UIKit

/// A search result is a real NavigationStack destination. Hiding its system
/// toolbar for the shared Qibi header must not disable UIKit's interactive pop.
/// The bridge is scoped to that one destination and restores the prior delegate
/// on exit; it does not replace gestures on Home, root tabs, or pushed details.
@MainActor
struct SearchInteractiveBack: UIViewControllerRepresentable {
    var isActive: Bool
    var returnRequested: () -> Bool
    var onReturnFinished: (Bool, String) -> Void
    var onInteractiveDockChange: (Bool) -> Void

    func makeUIViewController(context: Context) -> Marker { Marker() }
    func updateUIViewController(_ controller: Marker, context: Context) {
        controller.isActive = isActive
        controller.returnRequested = returnRequested
        controller.onReturnFinished = onReturnFinished
        controller.onInteractiveDockChange = onInteractiveDockChange
        controller.connectWhenReady()
    }
    static func dismantleUIViewController(_ controller: Marker, coordinator: ()) {
        controller.disconnect()
    }

    final class Marker: UIViewController, UIGestureRecognizerDelegate {
        var isActive = false
        // SwiftUI may remove this destination before updating its departing
        // representable. Read intent from the retained scene model, rather
        // than relying on a last Bool update arriving before didDisappear.
        var returnRequested: () -> Bool = { false }
        var onReturnFinished: (Bool, String) -> Void = { _, _ in }
        var onInteractiveDockChange: (Bool) -> Void = { _ in }
        private var pendingTransition = false
        private var registeredAnimatedCompletion = false
        private weak var departingNavigation: UINavigationController?
        private weak var departingOwner: UIViewController?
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
            guard let nav = navigationController ?? navigation,
                  let owner = stackOwner(in: nav) ?? destination else { return }
            departingNavigation = nav
            departingOwner = owner
            registeredAnimatedCompletion = false
            // Capture this completion independently of the marker. SwiftUI may
            // dismantle the representable before UIKit's final animation frame.
            if let transition = nav.transitionCoordinator ?? transitionCoordinator {
                pendingTransition = true
                let landing = nav.viewControllers.first
                let edge = nav.interactivePopGestureRecognizer
                let interactiveLanding: Bool
                if #available(iOS 26.0, *) {
                    interactiveLanding = isActive && UIDevice.current.userInterfaceIdiom == .phone &&
                        transition.initiallyInteractive && (edge?.state == .began || edge?.state == .changed) &&
                        landing != nil && landing !== owner && transition.viewController(forKey: .from) === owner &&
                        transition.viewController(forKey: .to) === landing
                } else {
                    interactiveLanding = false
                }
                #if DEBUG && targetEnvironment(simulator)
                let dockProbe = interactiveLanding && PresentationFixture.exercisesSearchReturn
                    ? view.window.map { SearchEdgeDockProbe(window: $0, transition: transition, edge: edge) } : nil
                #endif
                let finish = onReturnFinished
                let registered = transition.animate(alongsideTransition: nil) { [weak self, nav, owner] context in
                    #if DEBUG && targetEnvironment(simulator)
                    dockProbe?.finish(cancelled: context.isCancelled)
                    #endif
                    self?.pendingTransition = false
                    let removed = !nav.viewControllers.contains { $0 === owner }
                    if context.isCancelled {
                        self?.connectWhenReady()
                        // A cancelled detail push/tab change is not a search pop.
                        if context.viewController(forKey: .from) === owner {
                            finish(false, "coordinator,removed=\(removed ? 1 : 0)")
                        }
                    } else {
                        self?.disconnect()
                        if removed { finish(true, "coordinator,removed=1") }
                    }
                }
                registeredAnimatedCompletion = registered
                if !registered { pendingTransition = false }
                if registered && interactiveLanding {
                    #if DEBUG && targetEnvironment(simulator)
                    dockProbe?.start()
                    #endif
                    let change = onInteractiveDockChange
                    // Leave the UIKit appearance callback before updating SwiftUI.
                    // The same provider stays mounted through a successful pop.
                    DispatchQueue.main.async {
                        guard transition.isInteractive, !transition.isCancelled else { return }
                        change(true)
                    }
                    transition.notifyWhenInteractionChanges { context in
                        if context.isCancelled {
                            DispatchQueue.main.async { change(false) }
                        }
                    }
                }
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // Reduce Motion/nonanimated pops may have no coordinator. Never
            // treat a tab switch, pushed detail, or a generic teardown as pop.
            if !pendingTransition, !registeredAnimatedCompletion, returnRequested(),
               let nav = departingNavigation, let owner = departingOwner,
               !nav.viewControllers.contains(where: { $0 === owner }) {
                onReturnFinished(true, "no-animation,removed=1")
            }
            disconnect()
        }

        private func stackOwner(in nav: UINavigationController) -> UIViewController? {
            var owner: UIViewController = self
            while let parent = owner.parent, parent !== nav { owner = parent }
            return owner === self ? nil : owner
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

/// A detail shortcut removes two routes in one UIKit pop. The covered results
/// controller need not disappear a second time, so observe the actual landing.
@MainActor
struct SearchLandingReturnCompletion: UIViewControllerRepresentable {
    let requestedID: () -> UUID?
    let onLanded: (UUID) -> Void

    func makeUIViewController(context: Context) -> Marker {
        let marker = Marker()
        updateUIViewController(marker, context: context)
        return marker
    }

    func updateUIViewController(_ controller: Marker, context: Context) {
        controller.requestedID = requestedID
        controller.onLanded = onLanded
    }

    final class Marker: UIViewController {
        var requestedID: () -> UUID? = { nil }
        var onLanded: (UUID) -> Void = { _ in }
        private var reportedID: UUID?

        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard let id = requestedID(), let navigation = navigationController,
                  let landing = owner(in: navigation),
                  let transition = navigation.transitionCoordinator ?? transitionCoordinator,
                  transition.viewController(forKey: .to) === landing else { return }
            transition.animate(alongsideTransition: nil) { [weak self] context in
                if !context.isCancelled { self?.reportAtRoot(id) }
            }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let id = requestedID() { reportAtRoot(id) }
        }

        private func reportAtRoot(_ id: UUID) {
            guard id != reportedID, requestedID() == id,
                  isViewLoaded, view.window != nil, let navigation = navigationController,
                  let landing = owner(in: navigation), navigation.viewControllers.count == 1,
                  navigation.topViewController === landing else { return }
            reportedID = id
            onLanded(id)
        }

        private func owner(in navigation: UINavigationController) -> UIViewController? {
            var owner: UIViewController = self
            while let parent = owner.parent, parent !== navigation { owner = parent }
            return owner === self ? nil : owner
        }
    }
}
