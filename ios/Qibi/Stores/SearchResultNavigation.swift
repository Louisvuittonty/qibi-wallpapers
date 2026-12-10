import Combine
import Foundation

enum SearchResultRoute: Hashable {
    case results(UUID)
    case detail(resultID: UUID, wallpaper: Wallpaper, purity: PurityFilter)
}

/// The path belongs to NavigationStack, not to the lifetime of the result feed.
/// Even when the path becomes empty, keep the result and its tab/search host
/// alive until UIKit confirms the return. A cancelled swipe keeps the same feed.
@MainActor
final class SearchResultNavigation: ObservableObject {
    @Published private(set) var result: CollectionBrowsingSession?
    @Published private(set) var path: [SearchResultRoute] = []
    private(set) var shortcutReturnID: UUID?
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
        guard shortcutReturnID != session.id else { return }
        if let old = result, old !== session { old.discard() }
        shortcutReturnID = nil
        result = session
        path = [.results(session.id)]
    }

    func acceptPath(_ updated: [SearchResultRoute]) {
        guard let id = result?.id else { return }
        if !updated.isEmpty {
            // SwiftUI may write the outgoing stack during a programmatic return.
            guard shortcutReturnID == nil, updated.count <= 2, updated.first == .results(id) else { return }
            if updated.count == 2 {
                guard case .detail(let resultID, _, _) = updated[1], resultID == id else { return }
            }
        }
        // No feed clearing, no provider swap, and no new destination here.
        if path != updated { path = updated }
    }

    /// Ordinary back from Results removes just that route.
    func requestReturn() {
        guard let id = result?.id, path == [.results(id)] else { return }
        path = []
    }

    func requestReturnFromDetail(_ route: SearchResultRoute) {
        guard shortcutReturnID == nil, let id = result?.id,
              case .detail(let resultID, _, _) = route, resultID == id,
              path == [.results(id), route] else { return }
        shortcutReturnID = id
        path = []
    }

    func restoreCancelledReturn(of id: UUID) {
        guard result?.id == id, shortcutReturnID == nil, path.isEmpty else { return }
        path = [.results(id)]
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
        shortcutReturnID = nil
        path = []
        result = nil
        old?.discard()
    }
}
