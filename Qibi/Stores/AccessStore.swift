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
    private let preferences: any AccessPreferencesStore
    private let validator: APIKeyValidator
    private var validationID: UUID?
    private var didAttemptRestore = false
    private var needsKeyReadRetry = false

    convenience init() {
        self.init(secureStore: APIKeychain(), preferences: UserDefaultsAccessPreferences())
    }

    /// Custom secure stores default to memory-only preferences; tests never touch UserDefaults.
    init(secureStore: any APIKeySecureStore,
         preferences: (any AccessPreferencesStore)? = nil,
         validator: @escaping APIKeyValidator = { key in
             try await WallhavenAPI.shared.validateAPIKey(key)
         }) {
        self.secureStore = secureStore
        self.preferences = preferences ?? MemoryAccessPreferences()
        self.validator = validator
        loadSavedKey()
        // Initialization never grants access or starts networking. The app's stable root
        // .task calls restoreSavedAccessIfNeeded(); fresh installs still start guest/SFW.
    }

    private func loadSavedKey() {
        needsKeyReadRetry = false
        do {
            if let saved = try secureStore.readKey() {
                key = try APIKeyFormat.normalize(saved)
                hasAPIKey = true
                message = nil
            } else {
                preferences.rememberedAccess = nil
            }
        } catch is APIKeyFormat.ValidationError {
            preferences.rememberedAccess = nil
            message = "已保存的 API key 格式无效，未启用。请重新保存或删除。"
        } catch let error as APIKeychainError {
            needsKeyReadRetry = true
            message = "无法读取本机钥匙串。\(error.safeMessage) 敏感内容访问保持关闭。"
        } catch {
            // A temporarily locked Keychain must not erase the user's remembered choice.
            needsKeyReadRetry = true
            // Never surface arbitrary errors: their descriptions can contain secrets.
            message = "无法读取本机钥匙串。敏感内容访问保持关闭，请解锁设备后重试或重新保存。"
        }
    }

    /// Idempotent per instance. Restore a matching prior grant BEFORE awaiting any network.
    /// Revalidation is best-effort: temporary errors/cancellation retain prior verification
    /// and consent; only a definite 401 revokes both. Legacy keys are verified automatically
    /// but never receive consent. Attach this task outside views keyed by `revision`.
    func restoreSavedAccessIfNeeded() async {
        guard !didAttemptRestore, !Task.isCancelled else { return }
        let previousAccess = snapshot
        if needsKeyReadRetry {
            loadSavedKey()
            if needsKeyReadRetry { return } // A later call after unlock may retry.
        }
        didAttemptRestore = true
        guard let key else { return }
        let fingerprint = APIKeyFingerprint.make(for: key)
        if let remembered = preferences.rememberedAccess {
            if remembered.isValid && remembered.keyFingerprint == fingerprint {
                isKeyVerified = remembered.isKeyVerified
                sensitiveEnabled = remembered.sensitiveConsent
            } else {
                // Never let a different key inherit (or later resurrect) this grant.
                preferences.rememberedAccess = nil
            }
        }
        if snapshot != previousAccess { revision = UUID() }
        await validateSavedKey()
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
        } catch let error as APIKeychainError {
            message = "保存失败，未更新当前密钥。\(error.safeMessage) 敏感内容访问已关闭。"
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
        } catch let error as APIKeychainError {
            message = "删除失败，无法确认钥匙串密钥已移除。\(error.safeMessage) 敏感内容访问已关闭。"
            return false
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
        // An explicit OFF must be remembered even before the startup restore task runs.
        if !enabled, let remembered = preferences.rememberedAccess {
            preferences.rememberedAccess = remembered.isValid ? RememberedAccess(
                keyFingerprint: remembered.keyFingerprint,
                isKeyVerified: remembered.isKeyVerified, sensitiveConsent: false) : nil
        }
        guard enabled != sensitiveEnabled else { return }
        sensitiveEnabled = enabled
        persistCurrentAccess()
        authorizationNotice = nil
        revision = UUID()
        message = enabled
            ? "已记住此密钥的敏感内容授权；仍需在发现页筛选中主动选择，且须遵守当地法律与原站权限。"
            : "敏感内容访问已关闭，后续启动也将保持关闭。"
    }

    /// A rejection only applies to the credential and content session that issued the request.
    /// Authenticated SFW requests can also reject a key; consent need not currently be ON.
    func reportAuthorizationFailure(_ error: WallhavenAPIError?, for expectedRevision: UUID) {
        guard expectedRevision == revision, hasAPIKey, let error else { return }
        if let rejection = Self.authorizationRejection(error) {
            resetGateAndValidation()
            setAuthorizationNotice(rejection)
            revision = UUID()
        } else if error == .forbidden || error == .httpStatus(403) {
            // A blocked request (e.g. WAF/region policy) is not proof the key is invalid.
            setAuthorizationNotice(.forbidden)
        }
    }

    func validateSavedKey() async {
        guard !isValidating else { return }
        guard let savedKey = key else {
            message = "请先保存 API key；验证只使用已保存的密钥。"
            return
        }
        didAttemptRestore = true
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
            guard validationID == token, key == savedKey else { return }
            isKeyVerified = true
            // Persist the CURRENT choice, not the one captured before awaiting the request.
            // Turning consent off while revalidation is in flight must remain off.
            persistCurrentAccess()
            authorizationNotice = nil
            message = sensitiveEnabled
                ? "API Key 验证成功，已保留此前明确确认的敏感内容授权。"
                : "API Key 验证成功。可确认开启敏感内容；验证不会加载图片，也不会自动开启此选项。"
        } catch is CancellationError {
            guard validationID == token, key == savedKey else { return }
            message = isKeyVerified ? "复验已取消，已保留先前验证与授权选择。" : "验证已取消，未确认密钥有效性。"
        } catch {
            guard validationID == token, key == savedKey else { return }
            if let rejection = Self.authorizationRejection(error) {
                resetGateAndValidation()
                setAuthorizationNotice(rejection)
                revision = UUID()
            } else {
                message = Self.validationFailure(error)
                if isKeyVerified { message = (message ?? "") + " 已保留先前验证与授权选择。" }
            }
        }
    }

    private func persistCurrentAccess() {
        guard let key else { return }
        preferences.rememberedAccess = RememberedAccess(
            keyFingerprint: APIKeyFingerprint.make(for: key),
            isKeyVerified: isKeyVerified, sensitiveConsent: sensitiveEnabled && isKeyVerified)
    }

    private func resetGateAndValidation() {
        // Save/delete failures keep the original Keychain item but MUST NOT resurrect consent.
        preferences.rememberedAccess = nil
        didAttemptRestore = true
        sensitiveEnabled = false
        isKeyVerified = false
        authorizationNotice = nil
        validationID = nil
        isValidating = false
    }

    private static func authorizationRejection(_ error: Error) -> WallhavenAPIError? {
        guard let error = error as? WallhavenAPIError else { return nil }
        switch error {
        case .unauthorized, .httpStatus(401): return .unauthorized
        default: return nil
        }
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
        case .forbidden, .httpStatus(403):
            return "请求被拒绝（403）：可能与账户权限、网络地区或站点防护有关，不代表密钥无效。请稍后重试；已保存的密钥与授权选择未被修改。"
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
