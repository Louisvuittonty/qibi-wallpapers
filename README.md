# 栖壁 Qibi

**为屏幕寻找一处风景。** 独立实现的 Wallhaven 壁纸客户端，提供原生 iOS 和 Android 界面。

[![iOS](https://github.com/Louisvuittonty/qibi-wallpapers/actions/workflows/ios.yml/badge.svg)](https://github.com/Louisvuittonty/qibi-wallpapers/actions/workflows/ios.yml)
[![Android](https://github.com/Louisvuittonty/qibi-wallpapers/actions/workflows/android.yml/badge.svg)](https://github.com/Louisvuittonty/qibi-wallpapers/actions/workflows/android.yml)

**简体中文 · 无内购 · 无广告 · 无第三方统计 · 无开发者后端**

不是 Wallhaven 官方应用，也不是其他客户端的解锁／修改包。代码、图标和原生界面独立实现，不继承或检查其他应用的购买权益。

## 下载

在 [Releases](https://github.com/Louisvuittonty/qibi-wallpapers/releases) 获取已验证版本、SHA-256 和验证说明。最新提交不一定等于最新完成验收的安装包；具体状态以相应 Release 报告为准。

| 平台 | 安装包 | 系统要求 | 签名说明 |
|---|---|---|---|
| iOS / iPadOS | `Qibi_1.3.0_unsigned.ipa` | 17.0+ | 未签名，需自行合法签名安装 |
| Android | `Qibi_Android_1.0.0_debug.apk` | Android 8.0+ / API 26 | 可安装测试包，非正式发行签名 |
| Android | `Qibi_Android_1.0.0_release_unsigned.apk` | Android 8.0+ / API 26 | 未签名 Release，需自行签名后安装 |

Android 测试包使用 `.debug` 包名，可以与自行签名的 Release 并存。CI 调试证书不是长期发行证书，不保证跨运行覆盖更新；遇到签名冲突不要先卸载，以免丢失收藏。iOS 升级也应保持原包名和签名配置覆盖安装。

## 功能

- **首页**：随机、最新、热门（官方 `hot`）、排行榜；七个排行时段从近 1 天到近 1 年，翻页保留筛选及随机种子。
- **发现**：太空、摄影、自然、抽象等横向主题卡片与完整合集；预览固定为公开 SFW，不继承个人密钥或敏感偏好。
- **搜索与筛选**：关键词／原站标签语法、中文主题映射和本机历史；综合／动漫／人物非空组合，横向／纵向、比例及最低分辨率。
- **浏览**：原始尺寸驱动的稳定瀑布流、详情大图缩放、本机收藏和原站链接分享。
- **保存**：下载原图，50 MiB 上限。iOS 使用“仅添加”相册权限；Android 10+ 写入 MediaStore，Android 8–9 由用户选择文件位置，不申请读取图库或所有文件权限。
- **内容访问**：可选个人 Wallhaven API Key、官方验证、主动敏感内容授权与本机记忆；确定授权撤销后隐藏敏感内容但保留收藏记录。
- **外观**：深色、浅色、跟随系统。iOS 26 为原生 Liquid Glass；旧 iOS 和 Android 使用各自原生材质，不宣称安卓具有苹果系统效果。

两端共用产品行为与 API 协议，分别原生实现；没有 WebView 套壳，也没有账号登录、云同步、小组件或自动换壁纸。这里的“同步到 GitHub”指源码、构建流程和发行文件，**不会同步个人密钥、收藏或搜索历史**。

## 仓库结构

```text
ios/                     SwiftUI 应用、Xcode 工程、140 项 XCTest
  Qibi/  Tests/  scripts/
android/                 Kotlin + Jetpack Compose 应用、Gradle Wrapper、测试
  app/src/main/          界面、网络、加密存储与导出
  app/src/test/          离线 JVM 回归
  app/src/androidTest/   真实模拟器冒烟与截图
scripts/                 跨平台产物检查
docs/                    构建、架构、隐私和验证文档
.github/workflows/       iOS 与 Android 独立 CI
```

本次整理移动目录但保留 Git 历史，不重写旧提交或删除旧版本。iOS 子目录内工程及脚本仍可独立使用。

## 开发与验证

- [双平台构建指南](docs/BUILDING.md)
- [架构与安全边界](docs/ARCHITECTURE.md)
- [隐私说明](docs/PRIVACY.md)
- [版本变更](CHANGELOG.md)
- [iOS 使用与构建](ios/README.md) · [iOS 验收清单](ios/ACCEPTANCE.md)
- [Android 使用与构建](android/README.md)
- [问题反馈](https://github.com/Louisvuittonty/qibi-wallpapers/issues/new/choose)

CI 先运行真实编译及测试再上传产物，不用伪造 APK／IPA 替代失败。测试与截图不等于实体设备验收；重签安装、钥匙串／KeyStore、相册和不同网络仍需设备检查。

## 密钥、版权与独立性

从 [Wallhaven 官方设置](https://wallhaven.cc/settings/api) 获取自己的密钥，**不要发到聊天、Issue、日志或提交到 GitHub**。密钥仅以官方 `X-API-Key` 头发送到 API，不进入 URL、图片请求或分享链接。敏感内容需要个人权限、主动确认成年及当地合法；不绕过原站限制或限流。

图片版权归各自权利人，公开可访问不代表可以商用或再分发。仓库不附带壁纸图库；使用仍受 [Wallhaven 条款](https://wallhaven.cc/terms) 与图片许可约束。此仓库尚未另行声明开源许可证，公开可见不自动构成额外授权。
