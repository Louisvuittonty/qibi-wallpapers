import SwiftUI

@MainActor
struct APIKeySettingsView: View {
    @EnvironmentObject private var access: AccessStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var confirmsDelete = false
    @State private var confirmsSensitive = false
    @State private var consentRevision: UUID?

    private var keyStatus: String {
        if access.isValidating { return "正在连接 Wallhaven…" }
        if access.isKeyVerified { return "已验证 · 保存在本机" }
        return access.hasAPIKey ? "已保存，等待验证" : "尚未保存密钥"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
            QibiGlassSection("Wallhaven API key（可选）", footer: "输入框不会回显已有密钥，保存后即清空。保存成功会自动验证账户设置，不搜索或下载壁纸，也不会自动同意开启敏感内容。替换或删除密钥会关闭敏感访问。") {
                LabeledContent("本机状态", value: keyStatus)
                    .accessibilityIdentifier("apiKey.status")
                Divider()
                SecureField("粘贴新的 API key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .frame(minHeight: 44)
                    .accessibilityLabel("新的 Wallhaven API key")
                    .accessibilityIdentifier("apiKey.input")
                Button(access.hasAPIKey ? "替换并验证密钥" : "保存并验证密钥") {
                    let newKey = draft
                    draft = ""
                    if access.saveKey(newKey) {
                        Task { await access.validateSavedKey() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || access.isValidating)
                .accessibilityIdentifier("apiKey.save")
                Button {
                    draft = ""
                    Task { await access.validateSavedKey() }
                } label: {
                    HStack {
                        Label(access.isValidating ? "正在验证…" : "测试连接并验证密钥", systemImage: "network")
                        if access.isValidating { ProgressView() }
                    }
                }
                .disabled(!access.hasAPIKey || access.isValidating)
                .frame(minHeight: 44)
                .accessibilityIdentifier("apiKey.validate")
                Text("这里只检测官方账户设置接口；公共图库与图片 CDN 请在“设置 → 连接诊断”分别检查。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Divider()
                // Remains available after a read failure, so corrupt items can be removed.
                Button("删除本机 API key", role: .destructive) {
                    draft = ""
                    confirmsDelete = true
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("apiKey.delete")
            }

            if let message = access.message {
                QibiGlassSection("操作状态") {
                    Text(message).font(.callout)
                        .accessibilityLabel("操作状态：\(message)")
                        .accessibilityIdentifier("apiKey.message")
                }
            }

            QibiGlassSection("本机内容授权", footer: "本机会记住你的选择。首次开启须先验证密钥并主动确认；以后重启会自动恢复并复核，无需手动重开。授权不可用或关闭后仅显示 SFW。发现页也会记住上次分级；验证成功不等于原站允许访问所有内容。") {
                Toggle("允许敏感内容（Sketchy / NSFW）", isOn: Binding(
                    get: { access.sensitiveEnabled },
                    set: { enabled in
                        if enabled, access.isKeyVerified {
                            consentRevision = access.revision
                            confirmsSensitive = true
                        } else {
                            access.setSensitiveEnabled(false)
                        }
                    }
                ))
                .disabled(!access.isKeyVerified && !access.sensitiveEnabled)
                .accessibilityIdentifier("apiKey.sensitiveToggle")
            }

            QibiGlassSection("获取与保护密钥") {
                Link("前往 Wallhaven 官方 API key 设置", destination: URL(string: "https://wallhaven.cc/settings/api")!)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("apiKey.officialSettings")
                Text("API key 可访问账户接口，应像密码一样保护。请在官方账户设置中自行获取，不要发到聊天、截图或分享给他人。")
                Text("密钥只持久保存在本机钥匙串，其中的副本仅在设备解锁时可读取，不同步至 iCloud。验证和敏感内容请求仅通过 HTTPS 的 X-API-Key 请求头发给 Wallhaven API；访客浏览、图片下载、原站或分享链接不携带密钥。")
                Text("删除仅移除本机密钥，不会注销账户或撤销原站密钥。如怀疑泄露，请到 Wallhaven 官方设置中重新生成。")
            }
            .font(.callout)
            }
            .padding(18)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background { QibiCanvas() }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("API key 与内容")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除本机 API key？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除密钥", role: .destructive) { access.removeKey() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将关闭敏感内容访问。此操作不会在 Wallhaven 撤销密钥，也不会删除本机收藏。")
        }
        .alert("确认成年人及当地合法性", isPresented: $confirmsSensitive) {
            Button("我已成年，且当地法律允许") {
                guard consentRevision == access.revision, access.hasAPIKey else { return }
                access.setSensitiveEnabled(true)
                consentRevision = nil
            }
            Button("取消", role: .cancel) { consentRevision = nil }
        } message: {
            Text("仅当你已达到所在地法定成年年龄，且当地法律允许访问此类内容时开启。本机会记住这次选择；首次使用默认 SFW，之后沿用你在发现页主动选择的分级。此自我确认不是真正的年龄验证，也不会绕过 Wallhaven 账户限制。")
        }
        .onChange(of: access.revision) { _, _ in clearDraftAndConsent() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { clearDraftAndConsent() }
        }
        .onDisappear { clearDraftAndConsent() }
    }

    private func clearDraftAndConsent() {
        draft = ""
        confirmsSensitive = false
        consentRevision = nil
    }
}
