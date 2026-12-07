# Android 客户端

Kotlin + Jetpack Compose 原生实现，功能与栖壁 iOS 1.3.0 对齐；这是独立安卓版本，不是网页套壳。

- Android 8.0/API26 及以上，compile/target SDK35。
- 首页随机／最新／热门／七时段排行榜，组合分类与方向筛选，稳定瀑布流。
- 主题发现固定公开 SFW；独立搜索、历史、收藏、大图缩放、原图下载／分享。
- Material3 深浅色，四标签胶囊导航和独立搜索入口。
- 可选个人 API Key，通过AndroidKeyStore保护；主动授权及记忆，不自动开放敏感内容。
- 保存上限50MiB；Android10+写入MediaStore，Android8–9选择文件位置。无读取图库／所有文件权限。

## 构建

安装JDK17和Android SDK35后：

```sh
./gradlew --no-daemon testDebugUnitTest lintDebug assembleDebug assembleRelease
# 可用模拟器中
./gradlew --no-daemon connectedDebugAndroidTest
python3 ../scripts/verify_android.py --root .
```

详见 [双平台构建指南](../docs/BUILDING.md)。标准Google Linux Android构建工具在GitHub Ubuntu x86_64上运行；不在iOS容器伪造APK。

## 安装包及签名

- `Qibi_Android_1.0.0_debug.apk`：SDK调试证书签名、可安装测试，包名 `io.github.louisvuittonty.qibi.debug`。不是正式发行证书，CI不同运行可能变化，覆盖失败不要先卸载。
- `Qibi_Android_1.0.0_release_unsigned.apk`：未签名优化配置（当前未混淆），正式包名 `io.github.louisvuittonty.qibi`，需自行合法签名才能安装。

两种包名隔离，数据不会自动互迁。没有生产签名密钥或第三方登录权限。本仓库不发布AAB或上架Play商店。

## 测试边界

`src/test` 使用假密钥与合成JSON验证协议、分页、授权、收藏和下载规则。`src/androidTest` 在真实Android15模拟器验证中文界面、导航、排行范围、筛选、主题、搜索以及截图；不要求原站网络永远可用。没有真实NSFW图片测试，也没有用户实体设备验收。截图来自运行中的应用，不是设计稿。

密钥、访问范围、使用规则见 [隐私](../docs/PRIVACY.md) 和 [架构](../docs/ARCHITECTURE.md)。图片权利与内容分级由原站决定。
