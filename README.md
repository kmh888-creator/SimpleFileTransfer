# 局域网工具箱（原「简易文件传输」）

Android（Kotlin + Jetpack Compose + Material 3）与 iOS（SwiftUI）双端实现，协议完全互通。

## v3.0.0

- **统一的局域网服务**：传文件、文档协作、聊天、文件共享、内网测速、查找响铃全部走同一个原生 TCP 服务（端口 48970，每连接一条 JSON 行；配对与发现走 UDP 48971 / 发现广播），**不再内置任何网页服务或 HTML 页面**，所有界面都是原生 App。
- **启动检测**：打开 App 先检测统一服务是否在线（本机 `health` 健康检查）；不在线时显示全屏监测页（雷达动画 + 每秒自动检测），点「启用局域网服务」后检测到上线会自动进入主界面。
- **底部栏 5 个页签**：
  1. **传文件**：发送（选文件 → 已配对设备列表 → 实时速度与进度）；接收（显示文件详情，可接收或拒绝，拒绝后发送端立即停止并提示）。
  2. **文档**：本机文档 + 已配对设备上的文档都能打开；多人同时编辑同一篇文档，停止输入 0.9 秒自动保存，每 1.5 秒拉取对方修改，1～2 秒内同步。
  3. **聊天**：消息广播给全部已配对设备，显示送达状态与未读角标。
  4. **工具**：局域网扫描、内网测速、查找设备、文件共享（浏览/下载对方共享目录文件，直接上传文件到对方设备）、网络信息。
  5. **配对**：5 分钟有效的临时配对码 + 已配对设备列表。

## 统一服务协议（TCP 48970，JSON 行）

- 无需认证：`health` → `health_ok`
- 已配对认证（`fromId` + `token`）：
  - 文档：`docs_list`、`doc_get`、`doc_put`、`doc_delete`
  - 共享文件：`share_list`、`share_delete`、`share_download`（回复 `share_download_ok` 后流式发送文件字节）、`share_upload`（回复 `share_upload_ok` 后流式接收 N 字节，完成后 `share_upload_done`）
  - 原有：`offer` / `accept` / `reject` / `done`（传文件）、`chat`、`ring`、`speedtest`

## 构建

- Android：`./gradlew assembleRelease`（需 JDK 17、Android SDK 35；签名配置见 `app/build.gradle.kts`）。
- iOS：推送到 GitHub 后由 `.github/workflows/ios.yml` 在 macOS 上生成未签名 IPA 并发布 Release；也可本地 `xcodegen generate` 后用 Xcode 打开。
