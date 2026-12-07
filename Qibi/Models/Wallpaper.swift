import Foundation

struct WallpaperThumbs: Codable, Hashable, Sendable {
    let large: URL
    let original: URL
    let small: URL

    init(large: URL, original: URL, small: URL) {
        self.large = large
        self.original = original
        self.small = small
    }

    private enum CodingKeys: String, CodingKey { case large, original, small }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        large = try values.httpsURL(forKey: .large)
        original = try values.httpsURL(forKey: .original)
        small = try values.httpsURL(forKey: .small)
    }
}

struct WallpaperTag: Codable, Hashable, Sendable {
    let id: Int
    let name: String
}

struct WallpaperUploader: Codable, Hashable, Sendable {
    let username: String
}

struct Wallpaper: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let path: URL
    let thumbs: WallpaperThumbs
    let resolution: String
    let dimensionX: Int
    let dimensionY: Int
    let category: String
    let purity: String
    let fileSize: Int
    let fileType: String
    let views: Int
    let favorites: Int
    let colors: [String]
    let source: String
    let createdAt: String
    let tags: [WallpaperTag]?
    let uploader: WallpaperUploader?

    var isSFW: Bool { purity.lowercased() == "sfw" }

    // Intended for trusted fixtures/previews; decoded network and disk URLs are validated below.
    init(id: String, url: URL? = nil, path: URL, thumbs: WallpaperThumbs,
         resolution: String = "", dimensionX: Int = 0, dimensionY: Int = 0,
         category: String = "", purity: String = "sfw", fileSize: Int = 0,
         fileType: String = "", views: Int = 0, favorites: Int = 0,
         colors: [String] = [], source: String = "", createdAt: String = "",
         tags: [WallpaperTag]? = nil, uploader: WallpaperUploader? = nil) {
        self.id = id
        self.url = url ?? URL(string: "https://wallhaven.cc/w/")!.appendingPathComponent(id)
        self.path = path
        self.thumbs = thumbs
        self.resolution = resolution
        self.dimensionX = dimensionX
        self.dimensionY = dimensionY
        self.category = category
        self.purity = purity
        self.fileSize = fileSize
        self.fileType = fileType
        self.views = views
        self.favorites = favorites
        self.colors = colors
        self.source = source
        self.createdAt = createdAt
        self.tags = tags
        self.uploader = uploader
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, path, thumbs, resolution, category, purity
        case dimensionX = "dimension_x", dimensionY = "dimension_y"
        case fileSize = "file_size", fileType = "file_type"
        case views, favorites, colors, source, tags, uploader
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        guard Self.isValidID(id) else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: values,
                                                   debugDescription: "壁纸 ID 无效。")
        }
        path = try values.httpsURL(forKey: .path)
        thumbs = try values.decode(WallpaperThumbs.self, forKey: .thumbs)
        if try values.decodeIfPresent(String.self, forKey: .url) != nil {
            url = try values.httpsURL(forKey: .url)
        } else {
            url = URL(string: "https://wallhaven.cc/w/\(id)")!
        }
        dimensionX = max(0, try values.decodeIfPresent(Int.self, forKey: .dimensionX) ?? 0)
        dimensionY = max(0, try values.decodeIfPresent(Int.self, forKey: .dimensionY) ?? 0)
        resolution = try values.decodeIfPresent(String.self, forKey: .resolution)
            ?? (dimensionX > 0 && dimensionY > 0 ? "\(dimensionX)x\(dimensionY)" : "未知")
        category = try values.decodeIfPresent(String.self, forKey: .category) ?? ""
        // Missing purity is NOT assumed safe. API and favorites fail closed.
        purity = try values.decodeIfPresent(String.self, forKey: .purity) ?? "unknown"
        fileSize = max(0, try values.decodeIfPresent(Int.self, forKey: .fileSize) ?? 0)
        fileType = try values.decodeIfPresent(String.self, forKey: .fileType) ?? ""
        views = max(0, try values.decodeIfPresent(Int.self, forKey: .views) ?? 0)
        favorites = max(0, try values.decodeIfPresent(Int.self, forKey: .favorites) ?? 0)
        colors = try values.decodeIfPresent([String].self, forKey: .colors) ?? []
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? ""
        createdAt = try values.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        tags = try values.decodeIfPresent([WallpaperTag].self, forKey: .tags)
        uploader = try values.decodeIfPresent(WallpaperUploader.self, forKey: .uploader)
    }

    static func isValidID(_ value: String) -> Bool {
        value.range(of: "^[a-zA-Z0-9]{6}$", options: .regularExpression) != nil
    }
}

private extension KeyedDecodingContainer {
    func httpsURL(forKey key: Key) throws -> URL {
        let raw = try decode(String.self, forKey: key)
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self,
                                                   debugDescription: "图片地址必须是有效的 HTTPS URL。")
        }
        return url
    }
}
