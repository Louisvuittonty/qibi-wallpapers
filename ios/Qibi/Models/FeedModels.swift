import Foundation

enum FeedKind: String, CaseIterable, Identifiable, Sendable {
    case random, latest, popular, toplist, favorites, views
    var id: String { rawValue }
    var title: String {
        switch self {
        case .random: return "随机"; case .latest: return "最新"
        case .popular: return "热门"; case .toplist: return "排行榜"
        case .favorites: return "收藏最多"; case .views: return "浏览最多"
        }
    }
    var symbol: String {
        switch self {
        case .random: return "shuffle"; case .latest: return "clock"
        case .popular: return "flame"; case .toplist: return "chart.bar"
        case .favorites: return "heart"; case .views: return "eye"
        }
    }
    var apiValue: String {
        switch self {
        case .random: return "random"; case .latest: return "date_added"
        case .popular: return "hot"; case .toplist: return "toplist"
        case .favorites: return "favorites"; case .views: return "views"
        }
    }
}

enum TopRange: String, CaseIterable, Identifiable, Sendable {
    case oneDay = "1d", threeDays = "3d", oneWeek = "1w", oneMonth = "1M"
    case threeMonths = "3M", sixMonths = "6M", oneYear = "1y"
    var id: String { rawValue }
    var title: String { "最近" + shortTitle }
    var shortTitle: String {
        switch self {
        case .oneDay: return "1天"; case .threeDays: return "3天"
        case .oneWeek: return "1周"; case .oneMonth: return "1个月"
        case .threeMonths: return "3个月"; case .sixMonths: return "6个月"
        case .oneYear: return "1年"
        }
    }
}

enum SearchOrder: String, CaseIterable, Identifiable, Sendable {
    case descending = "desc", ascending = "asc"
    var id: String { rawValue }
    var title: String { self == .descending ? "降序" : "升序" }
    var toggled: SearchOrder { self == .descending ? .ascending : .descending }
}

enum WallpaperCategory: String, CaseIterable, Identifiable, Sendable {
    case all, general, anime, people, generalAnime, generalPeople, animePeople
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"; case .general: return "综合"
        case .anime: return "动漫"; case .people: return "人物"
        case .generalAnime: return "综合 + 动漫"; case .generalPeople: return "综合 + 人物"
        case .animePeople: return "动漫 + 人物"
        }
    }
    var apiValue: String {
        let bits = String(mask, radix: 2)
        return String(repeating: "0", count: 3 - bits.count) + bits
    }

    private var mask: UInt8 {
        switch self {
        case .all: return 0b111; case .general: return 0b100
        case .anime: return 0b010; case .people: return 0b001
        case .generalAnime: return 0b110; case .generalPeople: return 0b101
        case .animePeople: return 0b011
        }
    }

    /// Only individual category chips are selectable; combined values are selections.
    func includes(_ single: WallpaperCategory) -> Bool {
        guard single == .general || single == .anime || single == .people else { return false }
        return mask & single.mask != 0
    }

    /// Ignore non-single inputs and preserve the selection when removing its last category.
    func toggling(_ single: WallpaperCategory) -> WallpaperCategory {
        guard single == .general || single == .anime || single == .people else { return self }
        let nextMask = mask ^ single.mask
        return Self.allCases.first { $0.mask == nextMask } ?? self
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
        case .any: return "不限"; case .portrait: return "纵向"
        case .landscape: return "横向"; case .square: return "方形 · 1:1"
        case .ultrawide: return "超宽 · 21:9"
        }
    }
    var apiValue: String? {
        switch self { case .any: return nil; case .portrait: return "portrait"; case .landscape: return "landscape"; case .square: return "1x1"; case .ultrawide: return "21x9" }
    }
}

enum PurityFilter: String, CaseIterable, Identifiable, Sendable {
    case sfw, sketchyOnly, sfwAndSketchy, nsfw, all

    /// Only these three one-hot values are offered to the user as choices.
    static let singleChoiceCases: [PurityFilter] = [.sfw, .sketchyOnly, .nsfw]

    /// Upgrade legacy combined values to the least revealing choice. This keeps
    /// old preferences safe and guarantees that a single chip remains selected.
    var singleChoice: PurityFilter {
        switch self {
        case .sfw, .sketchyOnly, .nsfw: return self
        case .sfwAndSketchy, .all: return .sfw
        }
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sfw: return "安全 · SFW"
        case .sketchyOnly: return "敏感 · Sketchy"
        case .sfwAndSketchy: return "安全与敏感 · SFW + Sketchy"
        case .nsfw: return "成人 · NSFW"
        case .all: return "全部内容"
        }
    }
    var apiValue: String {
        switch self {
        case .sfw: return "100"
        case .sketchyOnly: return "010"
        case .sfwAndSketchy: return "110"
        case .nsfw: return "001"
        case .all: return "111"
        }
    }
    var requiresSensitiveAccess: Bool { self != .sfw }

    func includes(_ purity: String) -> Bool {
        switch purity.lowercased() {
        case "sfw": return self == .sfw || self == .sfwAndSketchy || self == .all
        case "sketchy": return self == .sketchyOnly || self == .sfwAndSketchy || self == .all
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
    var topRange: TopRange = .oneMonth
    var order: SearchOrder = .descending
    var isActive: Bool {
        category != .all || minimum != .any || ratio != .any || purity != .sfw
            || topRange != .oneMonth || order != .descending
    }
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
