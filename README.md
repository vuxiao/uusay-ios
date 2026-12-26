# UUSAY Native (iOS 26/27)

100% 纯原生 Swift 6 + SwiftUI 打造的 iOS 26/27 **Liquid Glass（液态玻璃）** Agent 客户端，直连自托管 `uusay-001` Rust 后端。

## 安全说明
- 仓库与编译出的 `UUSAY.ipa` **不包含**任何服务器地址、隐身路径、管理口令或 API Key。
- 首次启动填入一次连接信息后，管理口令仅加密存入本机 iPhone Keychain，支持面容 ID / 系统密码锁定。

## 自签安装
1. 在 GitHub Releases 下载最新未签名 `UUSAY.ipa`。
2. 使用 SideStore、AltStore、Sideloadly、轻松签或 ESign 导入自签安装。
3. 本工程由 GitHub Actions `macos-26`（Xcode 26 + iOS 26 SDK）自动构建并附带 SHA-256 校验值。

## 主要特性
- 启动直达新对话，纯原生 Liquid Glass 顶栏、底栏与自适应光学权限场（`MeshGradient`）
- 严格遵循空间因果动效：左上侧栏钮从左推开、头像从上向下弹出本对话设置、底栏 `+` 键盘弹起时原地向上展开、收起时贴底升起半屏面板
- 收起态单行玻璃胶囊 ⇄ 舒展态双行输入岛（`GlassEffectContainer` 流体形变）
- 思考/执行实时呼吸动效与可展开箭头，答完自动折叠
- `PhotosPicker` 原生选图、拍照、`VisionKit` 扫描文档、语音听写（`AVAudioEngine` + `SFSpeechRecognizer`）
- 沉浸式自适应深浅色操控台、完整系统文件管理器与实时代码编辑器（SHA-256 409 防覆盖冲突）
- 三层解耦设置（当前对话设置 / 助手档案 / 客户端体验设置），底部原生透明折射搜索条
