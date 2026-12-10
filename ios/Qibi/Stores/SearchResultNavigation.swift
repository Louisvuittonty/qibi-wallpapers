import Combine
import Foundation

/// The path belongs to NavigationStack, not to the lifetime of the result feed.
/// During an interactive pop SwiftUI may write [] before UIKit has finished
/// animating. Keep the destination and its tab/search host alive until UIKit
/// confirms that the pop completed; a cancellation keeps the exact same feed.
@MainActor
final class SearchResultNavigation: ObservableObject {
    @Published private(set) var result: CollectionBrowsingSession?
    @Published private(set) var path: [UUID] = []
    #if DEBUG && targetEnvironment(simulator)
    @Published private(set) var returnProof = ""
    private var returnEvents: [String] = []

    func noteNativeReturn(of id: UUID, didPop: Bool, source: String) {
        guard let result, result.id == id else { return }
        returnEvents.append("\(didPop ? "completed" : "cancelled")[\(source),valid=\(result.isValid ? 1 : 0),rows=\(result.feed.wallpapers.count)]")
        returnProof = returnEvents.joined(separator: ";")
    }
    #endif

    func show(_ session: CollectionBrowsingSession) {
        if let old = result, old !== session { old.discard() }
        result = session
        path = [session.id]
    }

    func acceptPath(_ updated: [UUID]) {
        guard let result, updated.isEmpty || updated == [result.id] else { return }
        path = updated
        // No feed clearing, no provider swap, and no new destination here.
    }

    func requestReturn() {
        guard result != nil else { return }
        path = []
    }

    func restoreCancelledReturn(of id: UUID) {
        guard result?.id == id else { return }
        if path != [id] { path = [id] }
    }

    /// Call only after a successful native pop completion, never on willDisappear.
    @discardableResult
    func finishReturn(of id: UUID) -> Bool {
        guard result?.id == id else { return false }
        #if DEBUG && targetEnvironment(simulator)
        returnEvents.append("finalized")
        returnProof = returnEvents.joined(separator: ";")
        #endif
        discard()
        return true
    }

    /// Authorization changes and new searches must still invalidate immediately.
    func discard() {
        let old = result
        path = []
        result = nil
        old?.discard()
    }
}
