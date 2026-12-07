import Foundation

struct APIAccess: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let apiKey: String?
    let allowsSensitive: Bool

    init(apiKey: String? = nil, allowsSensitive: Bool = false) {
        self.apiKey = apiKey
        self.allowsSensitive = allowsSensitive
    }

    static let publicOnly = APIAccess()
    var hasAPIKey: Bool { !(apiKey?.isEmpty ?? true) }
    var canAccessSensitive: Bool { hasAPIKey && allowsSensitive }

    func canView(_ wallpaper: Wallpaper) -> Bool {
        switch wallpaper.purity.lowercased() {
        case "sfw": return true
        case "sketchy", "nsfw": return canAccessSensitive
        default: return false
        }
    }

    var description: String {
        "APIAccess(apiKey: <redacted>, hasAPIKey: \(hasAPIKey), allowsSensitive: \(allowsSensitive))"
    }
    var debugDescription: String { description }
}

enum APIKeyFormat {
    enum ValidationError: Error, LocalizedError, Equatable {
        case invalid
        var errorDescription: String? {
            "API key 格式无效：应为 16–256 位英文字母或数字，不能包含内部空白、换行或其他符号。"
        }
    }

    static func normalize(_ raw: String) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...256).contains(key.utf8.count), key.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }) else { throw ValidationError.invalid }
        return key
    }
}
