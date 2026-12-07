import Foundation
import Combine

typealias APIKeyValidator = @Sendable (String) async throws -> Void

@MainActor
final class AccessStore: ObservableObject {
    @Published private(set) var hasAPIKey = false
    @Published private(set) var isKeyVerified = false
    @Published private(set) var sensitiveEnabled = false
    @Published private(set) var authorizationNotice: String?
    @Published private(set) var revision = UUID()
    @Published private(set) var message: String?
    @Published private(set) var isValidating = false

    private var key: String?
    private let secureStore: any APIKeySecureStore
    private let validator: APIKeyValidator
    private var validationID: UUID?

    convenience init() { self.init(secureStore: APIKeychain()) }

    init(secureStore: any APIKeySecureStore,
         validator: @escaping APIKeyValidator = { key in
             try await WallhavenAPI.shared.validateAPIKey(key)
         }) {
        self.secureStore = secureStore
        self.validator = validator
        do {
            if let saved = try secureStore.readKey() {
                key = try APIKeyFormat.normalize(saved)
                hasAPIKey = true
            }
        } catch is APIKeyFormat.ValidationError {
            message = "已保存的 API key 格式无效，未启用。请重新保存或删除。"
        } catch {
            // Never surface arbitrary errors: their descriptions can contain secrets.
            message = "无法读取本机钥匙串。敏感内容访问保持关闭，请解锁设备后重试或重新保存。"
        }
        // Consent is deliberately memory-only and always false on cold launch.
    }

    var snapshot: APIAccess { APIAccess(apiKey: key, allowsSensitive: sensitiveEnabled) }

    @discardableResult
    func saveKey(_ raw: String) -> Bool {
        resetGateAndValidation()
        defer { revision = UUID() }
        do {
            let normalized = try APIKeyFormat.normalize(raw)
            try secureStore.saveKey(normalized)
            key = normalized
            hasAPIKey = true
            message = "API key 已保存到本机钥匙串，尚未验证。敏感内容访问已关闭。"
            return true
        } catch is APIKeyFormat.ValidationError {
            message = "保存失败：API key 应为 16–256 位英文字母或数字，不得包含内部空白或换行。敏感内容访问已关闭。"
        } catch {
            message = "保存失败，未更新当前密钥。请解锁设备后重试；敏感内容访问已关闭。"
        }
        return false
    }

    @discardableResult
    func removeKey() -> Bool {
        // Even a failed deletion revokes consent and invalidates in-flight validation.
        resetGateAndValidation()
        defer { revision = UUID() }
        do {
            try secureStore.deleteKey()
            key = nil
            hasAPIKey = false
            message = "本机 API key 已删除，敏感内容访问已关闭。此操作不会在 Wallhaven 撤销密钥。"
            return true
        } catch {
            message = "删除失败，无法确认钥匙串密钥已移除。敏感内容访问已关闭，请解锁设备后重试。"
            return false
        }
    }

    func setSensitiveEnabled(_ enabled: Bool) {
        if enabled && !isKeyVerified {
            message = hasAPIKey ? "请先验证已保存的 API Key。" : "请先保存并验证 API Key。"
            return
        }
        guard enabled != sensitiveEnabled else { return }
        sensitiveEnabled = enabled
        authorizationNotice = nil
        revision = UUID()
        message = enabled
            ? "本次运行已允许敏感内容；仍需在发现页筛选中主动选择，且须遵守当地法律与原站权限。"
            : "敏感内容访问已关闭。"
    }

    /// A rejection only applies to the credential and content session that issued the request.
    func reportAuthorizationFailure(_ error: WallhavenAPIError?, for expectedRevision: UUID) {
        guard expectedRevision == revision, sensitiveEnabled,
              let error, error == .unauthorized || error == .forbidden else { return }
        resetGateAndValidation()
        setAuthorizationNotice(error)
        revision = UUID()
    }

    func validateSavedKey() async {
        guard !isValidating else { return }
        guard let savedKey = key else {
            message = "请先保存 API key；验证只使用已保存的密钥。"
            return
        }
        let token = UUID()
        validationID = token
        isValidating = true
        message = nil
        defer {
            if validationID == token {
                isValidating = false
                validationID = nil
            }
        }
        do {
            try Task.checkCancellation()
            try await validator(savedKey)
            try Task.checkCancellation()
            guard validationID == token else { return }
            isKeyVerified = true
            authorizationNotice = nil
            message = "API Key 验证成功。可确认开启敏感内容；验证不会加载图片，也不会自动开启此选项。"
        } catch is CancellationError {
            guard validationID == token else { return }
            message = "验证已取消，未确认密钥有效性。"
        } catch {
            guard validationID == token else { return }
            if let apiError = error as? WallhavenAPIError,
               apiError == .unauthorized || apiError == .forbidden {
                isKeyVerified = false
                sensitiveEnabled = false
                setAuthorizationNotice(apiError)
                revision = UUID()
            } else {
                message = Self.validationFailure(error)
            }
        }
    }

    private func resetGateAndValidation() {
        sensitiveEnabled = false
        isKeyVerified = false
        authorizationNotice = nil
        validationID = nil
        isValidating = false
    }

    private func setAuthorizationNotice(_ error: WallhavenAPIError) {
        let text = Self.validationFailure(error)
        message = text
        authorizationNotice = text
    }

    private static func validationFailure(_ error: Error) -> String {
        guard let error = error as? WallhavenAPIError else {
            return "验证未成功，请检查网络后重试。已保存的密钥未被修改。"
        }
        switch error {
        case .unauthorized:
            return "验证失败（401）：API key 无效、已撤销、过期或无权访问。请在官方设置中检查或重新生成；敏感内容访问已关闭。"
        case .forbidden:
            return "验证失败（403）：Wallhaven 拒绝访问。请检查账户权限或稍后重试；敏感内容访问已关闭。"
        case .rateLimited(let seconds):
            return "验证受限（429）：请求过于频繁，请在 \(max(1, seconds)) 秒后重试。这不代表密钥无效。"
        case .offline, .networkFailure:
            return "验证未成功：网络不可用或暂时无法连接 Wallhaven。请稍后重试。"
        case .timedOut:
            return "验证超时，未确认密钥有效性。请稍后重试。"
        case .invalidResponse, .invalidData:
            return "验证未成功：服务器未返回有效的账户设置。请稍后重试。"
        case .httpStatus(let status):
            return "验证未成功（HTTP \(status)），请稍后重试。"
        default:
            return "验证未成功，请检查 API key 和账户权限后重试。"
        }
    }
}
