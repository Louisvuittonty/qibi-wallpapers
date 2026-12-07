import Foundation

/// Stable search terms, deliberately separate from the localized display titles.
/// Discovery previews never inherit the Search tab's saved filters or API access.
enum DiscoveryTopic: String, CaseIterable, Identifiable, Sendable {
    case space, photography, mountain, ocean, forest, underwater, abstract, cityscape, scienceFiction

    var id: String { rawValue }

    var title: String {
        switch self {
        case .space: return "太空"
        case .photography: return "摄影"
        case .mountain: return "山峦"
        case .ocean: return "海洋"
        case .forest: return "森林"
        case .underwater: return "水下世界"
        case .abstract: return "抽象"
        case .cityscape: return "城市"
        case .scienceFiction: return "科幻"
        }
    }

    var query: String {
        switch self {
        case .space: return "space"
        case .photography: return "photography"
        case .mountain: return "mountain"
        case .ocean: return "ocean"
        case .forest: return "forest"
        case .underwater: return "underwater"
        case .abstract: return "abstract"
        case .cityscape: return "cityscape"
        case .scienceFiction: return "science fiction"
        }
    }

    static let natureTopics: [DiscoveryTopic] = [.mountain, .ocean, .forest, .underwater]
}

/// Keep the initial editorial layout small. City and science fiction remain
/// available topics without creating extra requests on the initial screen.
enum DiscoverySection: String, CaseIterable, Identifiable, Sendable {
    case space, photography, nature, abstract

    var id: String { rawValue }

    var title: String {
        switch self {
        case .space: return DiscoveryTopic.space.title
        case .photography: return DiscoveryTopic.photography.title
        case .nature: return "自然"
        case .abstract: return DiscoveryTopic.abstract.title
        }
    }

    var portraitTopic: DiscoveryTopic? {
        switch self {
        case .space: return .space
        case .photography: return .photography
        case .abstract: return .abstract
        case .nature: return nil
        }
    }
}
