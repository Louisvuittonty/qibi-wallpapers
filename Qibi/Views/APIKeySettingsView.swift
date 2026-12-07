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
        if access.isKeyVerified { return "本次运行已验证" }
        return access.hasAPIKey ? "已保存，待验证" : "未载入密钥"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("本机状态", value: keyStatus)
                SecureField("粘贴新的 API key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .accessibilityLabel("新的 Wallhaven API key")
                Button(access.hasAPIKey ? "替换已保存密钥" : "保存到钥匙串") {
                    let newKey = draft
                    draft = ""
                    access.saveKey(newKey)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    draft = ""
                    Task { await access.validateSavedKey() }
                } label: {
                    HStack {
                        Text(access.isValidating ? "正在验证…" : "验证已保存的 API key")
                        if access.isValidating { ProgressView() }
                    }
                }
                .disabled(!access.hasAPIKey || access.isValidating)
                // Remains available after a read failure, so corrupt items can be removed.
                Button("删除本机 API key", role: .destructive) {
                    draft = ""
                    confirmsDelete = true
                }
            } header: {
                Text("Wallhaven API key（可选）")
            } footer: {
                Text("输入框不预填或回显已有密钥，保存后即清空草稿。保存只检查格式；验证仅请求账户设置接口，不搜索或下载壁纸，不会采用账户默认筛选，也不会自动开启敏感内容。替换或删除密钥会关闭敏感访问。")
            }

            if let message = access.message {
                Section("操作状态") {
                    Text(message).font(.callout)
                        .accessibilityLabel("操作状态：\(message)")
                }
            }

            Section {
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
                .disabled(!access.isKeyVerified)
            } header: {
                Text("本次运行的内容授权")
            } footer: {
                Text("先验证已保存的密钥，再开启此选项。每次冷启动需重新验证和确认；打开后仍需在「发现 → 筛选」主动选择相应内容，默认仍为 SFW。")
            }

            Section("获取与保护密钥") {
                Link("前往 Wallhaven 官方 API key 设置", destination: URL(string: "https://wallhaven.cc/settings/api")!)
                Text("API key 可访问账户接口，应像密码一样保护。请在官方账户设置中自行获取，不要发到聊天、截图或分享给他人。")
                Text("密钥只持久保存在本机钥匙串，其中的副本仅在设备解锁时可读取，不同步至 iCloud。验证和敏感内容请求仅通过 HTTPS 的 X-API-Key 请求头发给 Wallhaven API；访客浏览、图片下载、原站或分享链接不携带密钥。")
                Text("删除仅移除本机密钥，不会注销账户或撤销原站密钥。如怀疑泄露，请到 Wallhaven 官方设置中重新生成。")
            }
            .font(.callout)
        }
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
            Text("仅当你已达到所在地法定成年年龄，且当地法律允许访问此类内容时开启。开启后仍需在发现页筛选中主动选择；此自我确认不是真正的年龄验证，也不会绕过 Wallhaven 账户限制。")
        }
        .onChange(of: access.revision) { _, _ in clearDraftAndConsent() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { clearDraftAndConsent() }
        }
        .onDisappear { clearDraftAndConsent() }
    }

    private func clearDraftAndConsent() {
        draft = ""
        confirmsSensitive = false
        consentRevision = nil
    }
}
