# 栖壁 Qibi

一款从零编写的简体中文 iOS 壁纸应用，基于 SwiftUI 与 Wallhaven 公开 API。

**无内购、无广告、无账号系统、无第三方统计 SDK。**

这不是原 Wallhaven iOS 应用的修改包、解锁包或官方客户端。没有复制上传 IPA 的程序、图标或其他素材，也不涉及原应用的购买权益。

## 功能

- 最新、近一个月热门榜、随机壁纸；随机翻页保持种子。
- 关键词搜索、中文快捷主题（映射为常用英文标签）。
- 综合 / 动漫 / 人物分类；画面比例、最低分辨率筛选。
- 自适应图片网格、大图缩放预览、壁纸详情、原站与来源链接。
- 本机收藏与收藏内搜索。
- 按需申请相册“仅添加”权限，保存原站原图，单张最大 50 MiB。
- 分享原站链接；浅色、深色和跟随系统主题。
- 中文错误提示与重试，不绕过原站限流或内容限制。
- **1.1.0：可选 Wallhaven API Key、原站验证和内容分级筛选。**

## 使用密钥和 NSFW 筛选

1. 在 [Wallhaven 官方账户设置](https://wallhaven.cc/settings/api) 获取你自己的 API Key，不要把密钥发送到聊天或提交到仓库。
2. 在栖壁「设置 → API Key 与内容」保存到钥匙串，再点「验证已保存的 API Key」。验证仅访问账户设置接口，不读取图片，不应用原站默认筛选。
3. 在同一页面确认成年且当地允许后开启敏感内容；到「发现 → 筛选 → 内容级别」选择 **成人 · NSFW**，也可按需选择 SFW + Sketchy 或全部，再点「应用」。

默认仍为 SFW，访客浏览不需要密钥。每次冷启动只保留密钥，须重新验证、确认和选分级。关闭访问、替换或删除密钥会隐藏这类内容，保留收藏记录。服务器拒绝已授权的请求时也会关闭敏感访问。内容分级以 Wallhaven 为准；本应用不绕过原站权限或当地限制。

不提供注册、账号密码登录、上传、云同步、小组件或自动设置系统壁纸。

## 运行要求

- iPhone / iPad：iOS / iPadOS 17.0 或更新。
- 构建：macOS + Xcode 16 或更新，Python 3。
- 不依赖 CocoaPods、Swift Package Manager 包或 XcodeGen。
- 普通 iPhone 上安装必须由使用者自行签名；“未签名”不代表免签安装。

## 构建未签名 IPA

```sh
python3 scripts/generate_project.py
bash scripts/build_unsigned.sh
```

成功后生成 `dist/Qibi_1.1.0_unsigned.ipa`。脚本明确关闭代码签名；不用开发者证书、描述文件或 Apple ID，也不执行签名导出。

Xcode 中也可以打开 `Qibi.xcodeproj`，选择 `Qibi` scheme。若要自行签名安装，请自行设置唯一 Bundle Identifier 和开发团队；不要把证书或私钥提交到仓库。

### GitHub Actions

打开仓库的 **Actions → Build unsigned IPA → Run workflow**（工作流实际名称以界面为准），或推送源码变更。工作流在 GitHub 的标准 macOS runner 上执行模拟器测试，再编译真机 arm64 应用并打包。成功运行的 Artifacts 中包含未签名 IPA、校验和及构建记录。

只读仓库权限，无部署操作，无签名密钥。公开仓库中的普通 GitHub-hosted runner 按 GitHub 的公开仓库政策提供；本工程不启用 larger runner 或付费构建服务。

## 目录

```text
Qibi/
  QibiApp.swift          应用入口
  Models/               壁纸与搜索参数
  Services/             API、图片加载、照片保存
  Stores/               分页状态与本地收藏
  Views/                原生 SwiftUI 界面
  Resources/            独立图标、权限说明、隐私清单
Tests/                  离线 XCTest
scripts/                工程生成、测试与打包脚本
.github/workflows/      macOS CI
```

## 数据与隐私

- 搜索和图片请求直连 `wallhaven.cc` 及其 HTTPS 图片域名，没有额外代理或开发者后端。
- 对方会收到网络请求所需的 IP、搜索词等，并按其[隐私政策](https://wallhaven.cc/privacy-policy)处理。
- 收藏 JSON 保存在 Application Support；主题偏好保存在 UserDefaults。密钥只持久保存在本机钥匙串（解锁时可读、不进行 iCloud 同步），仅通过 `X-API-Key` 请求头发往官方 Wallhaven API，不写进 URL、日志、图片请求或分享链接。签名身份改变可能需要重新录入密钥。
- 收藏不是原图备份：离线时图片不保证可用。卸载会移除本机收藏。
- 照片权限仅在点击保存时申请，只添加图片，不读取整个照片库。
- 原图保存使用临时文件，完成或失败后清理；预览缩图以控制内存。
- 原站 API 当前公布限额为每分钟 45 次。收到 429 后提示等待，不轮换身份或绕过限流。

## 使用说明

1. 打开“发现”，浏览最新、热门或随机壁纸。
2. 用英文关键词通常更容易匹配原站标签；中文快捷主题会自动填入英文词。
3. 比例与最低分辨率同时生效。找手机壁纸时可选 9:16 和手机分辨率，或不限分辨率。
4. 详情页点爱心加入本机收藏，点保存下载原图。
5. 保存后在系统“照片”的分享菜单中选择“用作墙纸”。本应用不会自动修改系统壁纸。

## 独立性与图片权利

代码、界面和图标为本次项目独立实现，不包含上传 IPA 的内容；应用拥有独立包名 `io.github.louisvuittonty.qibi`，不会覆盖原应用或读取其付费状态。

Wallhaven 中的图片归各自权利人所有。公开可访问不等于允许商用或再分发；使用前请自行确认授权。仓库不附带壁纸图片。原站[使用条款](https://wallhaven.cc/terms)、[API 文档](https://wallhaven.cc/help/api)仍适用。

本仓库公开可见，但未另行授予第三方图片许可；代码的正式发布许可由仓库所有者决定。

## 验证边界

编译、测试和产物校验以具体 GitHub Actions 运行及随交付附带的验证报告为准。模拟器测试不等同于实体设备测试；重签安装、照片授权与保存、不同网络环境下的完整体验仍需实际设备验收。
