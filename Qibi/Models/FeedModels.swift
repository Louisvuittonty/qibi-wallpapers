import Foundation

enum FeedKind: String, CaseIterable, Identifiable, Sendable {
    case latest, popular, random
    var id: String { rawValue }
    var title: String {
        switch self { case .latest: return "最新"; case .popular: return "热门"; case .random: return "随机" }
    }
    var symbol: String {
        switch self { case .latest: return "clock"; case .popular: return "flame"; case .random: return "shuffle" }
    }
    var apiValue: String {
        switch self { case .latest: return "date_added"; case .popular: return "toplist"; case .random: return "random" }
    }
}

enum WallpaperCategory: String, CaseIterable, Identifiable, Sendable {
    case all, general, anime, people
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"; case .general: return "综合"
        case .anime: return "动漫"; case .people: return "人物"
        }
    }
    var apiValue: String {
        switch self { case .all: return "111"; case .general: return "100"; case .anime: return "010"; case .people: return "001" }
    }
}

enum MinimumResolution: String, CaseIterable, Identifiable, Sendable {
    case any, desktopHD, phoneHD, ultraHD
    var id: String { rawValue }
    var title: String {
        switch self {
        case .any: return "不限"; case .desktopHD: return "桌面高清 · 1920×1080"
        case .phoneHD: return "手机高清 · 1080×1920"; case .ultraHD: return "4K · 3840×2160"
        }
    }
    var apiValue: String? {
        switch self { case .any: return nil; case .desktopHD: return "1920x1080"; case .phoneHD: return "1080x1920"; case .ultraHD: return "3840x2160" }
    }
}

enum AspectRatioFilter: String, CaseIterable, Identifiable, Sendable {
    case any, portrait, landscape, square, ultrawide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .any: return "不限"; case .portrait: return "竖屏 · 9:16"
        case .landscape: return "横屏 · 16:9"; case .square: return "方形 · 1:1"
        case .ultrawide: return "超宽 · 21:9"
        }
    }
    var apiValue: String? {
        switch self { case .any: return nil; case .portrait: return "9x16"; case .landscape: return "16x9"; case .square: return "1x1"; case .ultrawide: return "21x9" }
    }
}

enum PurityFilter: String, CaseIterable, Identifiable, Sendable {
    case sfw, sfwAndSketchy, nsfw, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sfw: return "安全 · SFW"
        case .sfwAndSketchy: return "安全与敏感 · SFW + Sketchy"
        case .nsfw: return "成人 · NSFW"
        case .all: return "全部内容"
        }
    }
    var apiValue: String {
        switch self {
        case .sfw: return "100"
        case .sfwAndSketchy: return "110"
        case .nsfw: return "001"
        case .all: return "111"
        }
    }
    var requiresSensitiveAccess: Bool { self != .sfw }

    func includes(_ purity: String) -> Bool {
        switch purity.lowercased() {
        case "sfw": return self == .sfw || self == .sfwAndSketchy || self == .all
        case "sketchy": return self == .sfwAndSketchy || self == .all
        case "nsfw": return self == .nsfw || self == .all
        default: return false
        }
    }
}

struct SearchFilters: Equatable, Sendable {
    var category: WallpaperCategory = .all
    var minimum: MinimumResolution = .any
    var ratio: AspectRatioFilter = .any
    var purity: PurityFilter = .sfw
    var isActive: Bool { category != .all || minimum != .any || ratio != .any || purity != .sfw }
}

struct SearchPage: Decodable, Sendable {
    let data: [Wallpaper]
    let meta: PageMeta
}

struct PageMeta: Decodable, Sendable {
    let currentPage: Int
    let lastPage: Int
    let perPage: Int
    let total: Int
    let seed: String?

    init(currentPage: Int, lastPage: Int, perPage: Int = 24, total: Int, seed: String? = nil) {
        self.currentPage = currentPage
        self.lastPage = lastPage
        self.perPage = perPage
        self.total = total
        self.seed = seed
    }

    private enum CodingKeys: String, CodingKey {
        case currentPage = "current_page", lastPage = "last_page", perPage = "per_page"
        case total, seed
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        currentPage = try values.decode(Int.self, forKey: .currentPage)
        lastPage = try values.decode(Int.self, forKey: .lastPage)
        if let number = try? values.decode(Int.self, forKey: .perPage) {
            perPage = number
        } else {
            // Wallhaven sends a decimal string here for authenticated searches,
            // and a JSON number for guest searches.
            let text = try values.decode(String.self, forKey: .perPage)
            guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(text) else {
                throw DecodingError.dataCorruptedError(forKey: .perPage, in: values,
                                                       debugDescription: "每页数量必须为正整数。")
            }
            perPage = number
        }
        total = try values.decode(Int.self, forKey: .total)
        seed = try values.decodeIfPresent(String.self, forKey: .seed)
        guard currentPage > 0, lastPage >= 0, perPage > 0, total >= 0,
              seed.map(Wallpaper.isValidID) ?? true else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "分页信息无效。"))
        }
    }
}
