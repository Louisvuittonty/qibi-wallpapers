# 构建与产物

## iOS

要求 macOS、完整 Xcode 26.2、Python 3；不需要签名证书或 Apple ID。

```sh
cd ios
python3 scripts/generate_project.py --check
bash scripts/test_simulator.sh
bash scripts/build_unsigned.sh
python3 scripts/capture_previews.py
```

输出 `ios/dist/Qibi_1.3.0_unsigned.ipa` 和 SHA-256。模拟器使用 iOS 26.x iPhone，默认优先新款全面屏；可显式设置 `SIMULATOR_UDID`。本机没有 Xcode 时脚本明确失败，不会生成占位安装包。

## Android

要求 JDK 17、Android SDK Platform 35 和对应 Build Tools；原生 Google Linux 构建工具要求匹配的 x86_64 环境。ARM64 Linux／iOS 容器不应直接执行 x86_64 AAPT2，推荐使用仓库 GitHub Actions 的 Ubuntu runner。

```sh
cd android
# 本地可用 Android Studio 的 SDK，勿提交 local.properties
./gradlew --no-daemon testDebugUnitTest lintDebug assembleDebug assembleRelease
# 已启动 Android 15/API35 模拟器后
./gradlew --no-daemon connectedDebugAndroidTest
python3 ../scripts/verify_android.py --root .
```

Gradle Wrapper 8.11.1 分发与 Wrapper JAR 均校验官方 SHA-256。AGP 8.9.1、Kotlin/Compose Compiler 2.1.20、compile/target SDK 35、min SDK 26；标准依赖来自 Google Maven 与 Maven Central。

- Debug：`app/build/outputs/apk/debug/app-debug.apk`，SDK 调试证书签名、包名 `io.github.louisvuittonty.qibi.debug`。
- Release：`app/build/outputs/apk/release/app-release-unsigned.apk`，不读取或创建正式签名配置、无签名发布。
- 审计整理后：`android/dist/Qibi_Android_1.0.0_debug.apk`、`Qibi_Android_1.0.0_release_unsigned.apk`、SHA-256、JSON 报告。

未签名 Release 不能直接安装。自行签名时用自己的安全 KeyStore，妥善保管签名密钥；不要提交仓库、发到聊天或在公共 CI 日志中输出密码。调试证书不是长期更新凭据；本项目不承诺跨次 CI 测试包兼容覆盖。

## 持续集成

- `.github/workflows/ios.yml`：macOS + Xcode、XCTest、真机 arm64 未签名 IPA、真实 iPhone 模拟器截图。
- `.github/workflows/android.yml`：Ubuntu + JDK17 + SDK35，JVM 测试、Lint、Debug/Release 编译，Android 15 x86_64 真模拟器 Compose 冒烟、截图、APK 审计。
- 两工作流按对应平台路径触发，也可手动运行；只读仓库权限，无生产签名密钥。测试失败时仍上传诊断，正式产物步骤只在前置验证成功时执行。
- 发行文件通过 Releases 发布，不向 Git 源码历史添加大二进制。Release 绑定具体提交及成功 Actions URL，并带 SHA-256 和验证边界。

## 校验与边界

iOS 审计 ZIP CRC、路径、Info.plist、arm64 真机 Mach-O、最低系统及无代码签名／描述文件。Android 审计 ZIP、DEX/Manifest、包名/版本/最低和目标SDK、权限、debug签名及release无签名，并统计 JUnit 报告。

公开联网测试只使用 SFW；敏感访问回归使用合成元数据和假密钥。真实模拟器截图不是设计稿，但也不能替代实体设备钥匙串、AndroidKeyStore、相册、硬件返回、旋转／后台恢复验收。APK 跨 ABI 不依赖私有 native 图像库；具体 APK 的原生依赖情况以审计为准。
