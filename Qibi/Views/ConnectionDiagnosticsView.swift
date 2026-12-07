import SwiftUI
import UIKit

@MainActor
struct ConnectionDiagnosticsView: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var access: AccessStore
    @StateObject private var diagnostics = ConnectionDiagnostics()
    @State private var checkTask: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Label("分别检查图库、图片服务器与授权", systemImage: "network")
                    .font(.headline)
                Text("只在点击后运行。会读取公开图库、下载一张 SFW 缩略图；如已开启敏感内容，则只检查 NSFW 列表元数据，不下载其图片。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    let policy = access.snapshot
                    let revision = access.revision
                    checkTask = Task {
                        let failure = await diagnostics.run(access: policy)
                        guard !Task.isCancelled else { return }
                        access.reportAuthorizationFailure(failure, for: revision)
                        checkTask = nil
                    }
                } label: {
                    HStack {
                        Label(diagnostics.isRunning ? "正在检查…" : "开始检查", systemImage: "stethoscope")
                        Spacer()
                        if diagnostics.isRunning { ProgressView() }
                    }
                }
                .disabled(diagnostics.isRunning)
                .accessibilityIdentifier("diagnostics.start")
            }
            if !diagnostics.checks.isEmpty {
                Section("检查结果") {
                    ForEach(diagnostics.checks) { item in
                        VStack(alignment: .leading, spacing: 7) {
                            Label(item.title, systemImage: symbol(item.state))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(color(item.state))
                            Text(item.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
            if diagnostics.completedAt != nil && !diagnostics.isRunning {
                Section {
                    ShareLink(item: diagnostics.report) {
                        Label("分享脱敏诊断报告", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("diagnostics.share")
                } footer: {
                    Text("报告不含密钥、账号资料、搜索词或图片地址。可以把报告发来定位故障，不需要再次提供密钥。")
                }
            }
            Section("网络提示") {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label("打开栖壁系统设置", systemImage: "gear")
                }
                .accessibilityIdentifier("diagnostics.systemSettings")
                Text("如果公开图库也失败，请先确认系统设置中允许栖壁使用无线局域网与蜂窝网络。浏览器可访问不代表应用会走相同的 VPN/代理路线。")
                Text("如果只有图片 CDN 失败，则 API 密钥通常不是原因；请检查图片域名的网络连通性。限流、服务维护和临时网络故障也可能影响访问。")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .navigationTitle("连接诊断")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: access.revision) { _, _ in checkTask?.cancel(); checkTask = nil }
        .onDisappear { checkTask?.cancel(); checkTask = nil }
    }

    private func symbol(_ state: ConnectionCheck.State) -> String {
        switch state {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .skipped: return "minus.circle"
        }
    }
    private func color(_ state: ConnectionCheck.State) -> Color {
        switch state { case .passed: return .green; case .failed: return .orange; case .skipped: return .secondary }
    }
}
