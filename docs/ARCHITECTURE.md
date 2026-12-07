# 架构与安全边界

## 原生实现

| 层 | iOS | Android |
|---|---|---|
| 界面 | SwiftUI、UIKit 缩放 | Jetpack Compose、Material 3 |
| 网络 | URLSession + WallhavenAPI | OkHttp + WallhavenClient |
| 数据 | Codable、纯分页模型 | Kotlin data class、严格 JSON decoder |
| 分页 | FeedStore generation | FeedSession generation |
| 收藏 | 原子本机 JSON | 本机原子 JSON |
| 密钥 | Keychain WhenUnlockedThisDeviceOnly | AndroidKeyStore AES/GCM 包装的本机密文 |
| 相册 | Photos add-only | API29+ MediaStore；API26–28系统创建文件 |

协议与产品模型相同，代码分别实现，避免为强行共享代码引入账号／中转服务或 WebView。

## 请求隔离

- 默认 SFW，不需密钥。发现预览固定公开 SFW，不从首页继承私密访问。
- Key 只经官方 HTTPS API `X-API-Key`，不放在 URL、日志、图片头、异常消息或分享文本。
- 禁止 API／图片重定向；API 限制 Wallhaven 官方 origin/path，图片限制官方 HTTPS CDN。输入的 `+`、`&`、空格及中文由 URL builder 编码，不能注入授权参数。
- 敏感筛选在发送、解码、网格／详情、收藏展示、下载发布前重复检查。未知分级和不匹配响应拒绝，不能默认为 SFW。
- 保存/验证密钥不自动同意敏感访问。明确成年及当地允许后才启用，并将已验证授权绑定当前密钥记忆；替换／删除／401撤销时隐藏相关内容，保留收藏记录。网络错误或403不自动抹掉本机选择。
- 请求429遵循 cooldown，无账号轮换或循环重试。

## 分页与布局

查询、分类、方向、最低分辨率、分级、排序、排行榜范围构成配置快照；配置变化清除旧列表并递增 generation。取消请求和晚到响应双重保护，翻页去重并保序，随机种子不因翻页改变。失败仅在用户重试后继续。

瀑布流根据图片宽高规划确定性最短列（平局左优先），比例钳制0.45…2；缺尺寸回退方形。同宽追加不会重排已有卡片。懒布局可接近视口预取，不能以生命周期回调声称精确触底。

## 数据与导出

- GitHub 保存源码与构建发行文件，**不保存或同步用户密钥、收藏、搜索历史**。
- 收藏损坏时保留原始文件，不静默清空覆盖。所有写入应报告真实结果。
- 原图50MiB上限，流式处理，临时输出失败／取消清理；导出前再次检查权限。密钥不发送到图片CDN。
- Android 不申请图库读取、所有文件、通知或自动安装权限；仅互联网及网络状态。备份／设备迁移排除应用私密数据；敏感访问启用时用 FLAG_SECURE/近期任务保护。
- 不包含内购、广告、统计、推送、注册或云同步。
