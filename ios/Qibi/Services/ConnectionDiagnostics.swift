import Foundation
import Combine
import UIKit

struct ConnectionCheck: Identifiable {
    enum State { case passed, failed, skipped }
    let id = UUID()
    let title: String
    let state: State
    let detail: String
}

/// An on-demand, redacted check. No wallpaper identifiers, URLs or credentials enter its report.
@MainActor
final class ConnectionDiagnostics: ObservableObject {
    @Published private(set) var checks: [ConnectionCheck] = []
    @Published private(set) var isRunning = false
    @Published private(set) var completedAt: Date?
    private let api: WallhavenAPI
    private let imageCheck: @Sendable (URL) async throws -> Void

    init(api: WallhavenAPI = .shared,
         imageCheck: @escaping @Sendable (URL) async throws -> Void = { url in
             _ = try await ImagePipeline.shared.image(for: url, maxPixel: 160)
         }) {
        self.api = api
        self.imageCheck = imageCheck
    }

    var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        var lines = ["栖壁连接诊断", "应用：\(version) · iOS \(UIDevice.current.systemVersion)",
                     "报告不含密钥、账号资料、搜索词或图片链接。"]
        if let completedAt { lines.append("时间：\(completedAt.formatted())") }
        lines += checks.map { item in
            let status: String
            switch item.state { case .passed: status = "通过"; case .failed: status = "失败"; case .skipped: status = "跳过" }
            return "\(item.title)：\(status) — \(item.detail)"
        }
        return lines.joined(separator: "\n")
    }

    @discardableResult
    func run(access: APIAccess) async -> WallhavenAPIError? {
        guard !isRunning else { return nil }
        isRunning = true
        checks = []
        completedAt = nil
        defer { isRunning = false; completedAt = Date() }
        var sample: Wallpaper?
        var authorizationError: WallhavenAPIError?
        do {
            let page = try await api.search(query: "", kind: .latest, filters: SearchFilters(),
                                            page: 1, seed: nil, access: .publicOnly)
            try Task.checkCancellation()
            sample = page.data.first
            append("公开图库 API", .passed, "成功读取 \(page.data.count) 条 SFW 数据，未发送密钥。")
        } catch {
            guard !Task.isCancelled else { return nil }
            append("公开图库 API", .failed, Self.safeMessage(error))
        }
        guard !Task.isCancelled else { return nil }
        if let sample {
            do {
                _ = try await api.detail(id: sample.id, access: .publicOnly)
                try Task.checkCancellation()
                append("壁纸详情 API", .passed, "公开详情数据可正常解析。")
            } catch {
                guard !Task.isCancelled else { return nil }
                append("壁纸详情 API", .failed, Self.safeMessage(error))
            }
            do {
                try await imageCheck(sample.thumbs.small)
                try Task.checkCancellation()
                append("图片 CDN", .passed, "一张公开 SFW 缩略图已成功下载并解码，未发送密钥。")
            } catch {
                guard !Task.isCancelled else { return nil }
                append("图片 CDN", .failed, Self.safeMessage(error))
            }
        } else {
            append("壁纸详情 / 图片 CDN", .skipped, "公开列表无可用数据，未尝试图片请求。")
        }
        guard !Task.isCancelled else { return nil }
        if let key = access.apiKey {
            do {
                try await api.validateAPIKey(key)
                try Task.checkCancellation()
                append("已保存密钥", .passed, "官方账户设置接口接受此密钥。")
                if access.canAccessSensitive {
                    let page = try await api.search(query: "", kind: .latest,
                        filters: SearchFilters(purity: .nsfw), page: 1, seed: nil, access: access)
                    try Task.checkCancellation()
                    append("NSFW 列表授权", .passed, "成功读取 \(page.data.count) 条元数据；未下载、展示或保存 NSFW 图片。")
                } else {
                    append("NSFW 列表授权", .skipped, "你未开启敏感内容，诊断不会替你开启。")
                }
            } catch {
                guard !Task.isCancelled else { return nil }
                if let error = error as? WallhavenAPIError, error == .unauthorized || error == .forbidden {
                    authorizationError = error
                }
                append("密钥 / 内容授权", .failed, Self.safeMessage(error))
            }
        } else {
            append("密钥 / 内容授权", .skipped, "本机未载入密钥；公开图库仍应可用。")
        }
        return authorizationError
    }

    private func append(_ title: String, _ state: ConnectionCheck.State, _ detail: String) {
        checks.append(ConnectionCheck(title: title, state: state, detail: detail))
    }

    static func safeMessage(_ error: Error) -> String {
        if let error = error as? WallhavenAPIError { return error.errorDescription ?? "API 检查失败。" }
        if let error = error as? ImagePipelineError { return error.errorDescription ?? "图片检查失败。" }
        // Never expose arbitrary errors: a URL, credential or response body may be in them.
        return "连接未完成，请检查此应用的联网权限、网络及 VPN/代理后重试。"
    }
}
