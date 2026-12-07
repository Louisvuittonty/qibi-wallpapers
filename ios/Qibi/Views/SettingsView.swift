import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @EnvironmentObject private var access: AccessStore
    @AppStorage("appearance") private var appearance = 0
    @State private var confirmsClear = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.2"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
            QibiGlassSection("") {
                HStack(spacing: 16) {
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(QibiTheme.accent)
                        .frame(width: 68, height: 68)
                        .background(QibiTheme.mint.opacity(0.35), in: RoundedRectangle(cornerRadius: 20))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("栖壁").font(.title2.bold())
                        Text("纯粹的壁纸，简单的日常。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("独立版 · \(version)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
            }
            QibiGlassSection("Wallhaven") {
                NavigationLink {
                    APIKeySettingsView()
                } label: {
                    settingsLinkLabel("API Key 与内容", symbol: "key")
                }
                .accessibilityIdentifier("settings.apiKey")
                Divider()
                NavigationLink {
                    ConnectionDiagnosticsView()
                } label: {
                    settingsLinkLabel("连接诊断", symbol: "network")
                }
                .accessibilityIdentifier("settings.connectionDiagnostics")
                Text("分别检查公共图库、图片 CDN 与密钥授权；诊断报告不包含密钥。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            QibiGlassSection("外观") {
                Picker("界面主题", selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearance")
            }
            QibiGlassSection("本地数据", footer: "收藏不是图片备份，也不会与原应用或 Wallhaven 账号同步。卸载应用会移除本机收藏。保存到相册的图片不受影响。") {
                LabeledContent("可显示的本机收藏", value: "\(favorites.wallpapers.filter { access.snapshot.canView($0) }.count) 张")
                Divider()
                Button("清空本机收藏", role: .destructive) { confirmsClear = true }
                    .disabled(favorites.wallpapers.isEmpty)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("settings.clearFavorites")
            }
            QibiGlassSection("帮助") {
                NavigationLink {
                    HelpView()
                } label: {
                    settingsLinkLabel("使用与隐私", symbol: "questionmark.circle")
                }
                .accessibilityIdentifier("settings.help")
                Divider()
                Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                    Label("管理照片与网络权限", systemImage: "gear")
                        .frame(minHeight: 44)
                }
                Link(destination: URL(string: "https://wallhaven.cc")!) {
                    Label("访问 Wallhaven 原站", systemImage: "globe")
                        .frame(minHeight: 44)
                }
                Link(destination: URL(string: "https://github.com/Louisvuittonty/qibi-wallpapers")!) {
                    Label("查看项目源码", systemImage: "curlybraces")
                        .frame(minHeight: 44)
                }
            }
            QibiGlassSection("关于栖壁") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("无内购 · 无广告 · 可选 API Key")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(QibiTheme.accent)
                    Text("栖壁是独立编写的非官方客户端，与原 Wallhaven iOS 应用及其购买权益无关。壁纸数据来自 Wallhaven 公开接口，图片权利归原作者所有。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            }
            .padding(18)
            .padding(.bottom, 100)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .background { QibiCanvas() }
        .navigationTitle("设置")
        .confirmationDialog("清空全部本机收藏？", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("清空收藏", role: .destructive) { favorites.removeAll() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("此操作无法撤销，不会删除已经保存到相册的图片。")
        }
    }

    private func settingsLinkLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(QibiTheme.accent)
                .frame(width: 24)
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct HelpView: View {
    var body: some View {
        List {
            Section("如何搜索") {
                Text("原站主要使用英文标签。点击底部独立搜索按钮输入 nature、minimalism、city 等词，或在发现页选择中文主题。搜索也支持原站语法，例如 +nature -people。")
                Text("热门使用原站 hot 排序；排行榜可选择近 1 天至近 1 年的七个范围。随机翻页保持同一个种子，下拉刷新会开启新一轮。")
            }
            Section("如何下载和设为壁纸") {
                Text("打开壁纸后点“保存原图”，首次使用时允许添加照片。只申请向相册添加图片的权限，不读取你的照片库。单张原图限制为 50 MiB，以避免异常下载。")
                Text("保存后在系统“照片”中打开图片，通过分享菜单选择“用作墙纸”。应用不会自动修改系统壁纸。")
                Text("预览图会按屏幕缩小以节省内存；保存到相册的是原站提供的原图。")
            }
            Section("网络与访问限制") {
                Text("默认访客浏览 SFW，不发送 API Key。成年用户可在「设置 → API Key 与内容」保存并验证自己的 Wallhaven 密钥，主动确认允许敏感内容后选择所需分级。本机会记住授权选择与首页筛选；重新启动会自动恢复并复核，授权不可用时仅显示 SFW，不需要手动重新开启。本应用不会绕过原站权限。")
                Text("网络、原站维护或限流可能影响加载。官方 API 当前限额为每分钟 45 次；收到提示后请稍后重试。关闭敏感访问后，相关收藏会隐藏但不会被删除。")
                Text("收藏记录在本机，即使断网也能查看允许显示的列表，但图片并不保证离线可用。")
            }
            Section("数据与隐私") {
                Text("本应用没有内购、广告或统计 SDK，不向开发者服务器上传个人信息。搜索词和图片请求会直接发送至 Wallhaven 及其图片域名，对方仍会接收连接所需的 IP 等信息，并按其隐私政策处理。")
                Text("密钥仅持久保存在本机钥匙串，只用于官方 HTTPS API 请求头。主题和收藏存在应用目录。使用系统分享或打开原站后，对应服务会按其自身政策处理数据。")
                Link("Wallhaven 隐私政策", destination: URL(string: "https://wallhaven.cc/privacy-policy")!)
            }
            Section("版权与独立性") {
                Text("代码与界面为独立实现，未复用上传 IPA 的可执行代码、图标或其他素材。栖壁不是 Wallhaven 官方应用，也不会读取、解锁或迁移原应用的付费权益。")
                Text("图片版权及其他权利归各自权利人。公开可浏览或可下载并不代表可自由商用；使用或转载前请确认授权，必要时在原站查看来源。")
                Link("Wallhaven 使用条款", destination: URL(string: "https://wallhaven.cc/terms")!)
            }
        }
        .navigationTitle("使用与隐私")
        .navigationBarTitleDisplayMode(.inline)
    }
}
