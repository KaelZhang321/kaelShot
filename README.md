# kaelShot

**开源、原生的 macOS 全能截图、标注、贴图、取色、长截图与录屏工具**

基于 Swift 6 + SwiftUI / AppKit 与模块化 SPM 架构构建，支持 macOS 15.0+（Apple Silicon & Intel），完全遵循 MIT 协议开源，无付费墙、无第三方遥测、无强制外联更新端点。

---

## 核心特性

### 1. All-in-One 全能截图与取色
- **浮动全能 HUD**：同一工具栏内快速切换区域、全屏、窗口、长截图、延时、OCR、取色器与录屏。
- **精准选区控制**：拖拽移动/缩放选区、按比例锁定（自由 / 1:1 / 4:3 / 16:9 / 固定像素尺寸）、**原位标注**。
- **屏幕取色器 & 像素放大镜（Clean-room 原生实现）**：
  - 实时 11×11 像素网格放大镜与高对比度中心准星，支持多显示器 Retina 采样。
  - **点击 / Return** 一键复制色值并弹出通知；**Tab** 循环切换 `HEX` / `RGB` / `HSL` / `SwiftUI` 格式；**方向键** 1px 像素微调；**P** 键直接将色卡悬浮贴图到桌面。
  - 集成于菜单栏、All-in-One 截图 HUD、自定义全局快捷键以及 `kaelshot://grab/color-picker` 自动化 URL。

### 2. 增强型滚动长截图（融合 ScrollSnap 拼接引擎）
- **混合 Vision + 多列像素重叠校验**：结合 Vision 图像配准与 ScrollSnap 的三列粗到细像素重叠算法，在固定顶栏/底栏、动画侧栏、窄单列文本、亚像素抗锯齿与渐变背景场景下依然稳定对齐，拒绝误匹配和空白帧。
- **回滚防重复（Backtracking）**：滚动过程中意外向上回滚后继续向下，自动跟踪视口位置而不裁剪或重复拼接。
- **底部懒加载重绘刷新**：对刚拼接的底部边缘条带在进入视口后自动刷新，避免异步渲染导致的黑边或未绘制区域。
- **结束补帧**：点击完成时自动补采末帧，避免丢失最后一次滚动内容。

### 3. 标注编辑器与截图美化
- 箭头、矩形、椭圆、自由画笔、荧光笔、步骤计数器、文字、马赛克/模糊、裁剪。
- **截图美化（Beautify）**：渐变/纯色背景、内边距、圆角、阴影，一键导出高颜值分享图。
- **快速操作浮窗（Quick Access）**：复制、保存、标注、OCR、翻译、贴图、拖拽与云端上传。

### 4. 悬浮贴图（Desktop Pin）
- 支持区域截图直接贴图、剪贴板图片/文本/颜色/文件悬浮贴图。
- 支持置顶悬浮、透明度调节、锁定、穿透点击与一键隐藏/显示所有贴图。

### 5. OCR 文字识别 & 截图翻译
- 基于 Apple Vision 框架的离线即时 OCR 与可视化文本块点选。
- 截图后直接 OCR 并调用系统或自定义翻译服务，支持翻译结果卡片悬浮置顶。

### 6. 录屏与内置视频编辑器
- 支持 **MP4 视频** 与 **GIF** 录制、系统音频 + 麦克风同步录制、倒计时提示。
- **摄像头画中画（PiP）**：4 种形状（圆形/方形/竖屏/横屏），支持悬停淡出与点击穿透。
- **录屏编辑器**：裁剪时间线、智能缩放建议、光标平滑轨迹、按键可视化与背景美化导出。

### 7. 全局快捷键、历史记录与自动化
- 基于 `KeyboardShortcuts` 的全量可自定义全局快捷键，并支持接管系统 `⇧⌘3 / ⇧⌘4 / ⇧⌘5`。
- 持久化截图/录屏历史管理与自动保留策略。
- 支持 `kaelshot://grab/...` 自动化 URL（兼容 Raycast、Alfred、Apple Shortcuts）。
- 可选自建对象存储分享（Cloudflare R2 / S3 / 腾讯云 COS / 阿里云 OSS）。

---

## 环境要求与从源码构建

**环境要求**：macOS 15.0+、Xcode 16+（已验证 Xcode 27.2 / Swift 6.4.2）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)

```bash
# 1. 安装 XcodeGen（若尚未安装）
brew install xcodegen

# 2. 生成 Xcode 工程
xcodegen generate

# 3. 命令行构建 Debug 版 kaelShot.app（无需付费开发者证书）
xcodebuild -project kaelShot.xcodeproj -scheme kaelShot -configuration Debug CODE_SIGNING_ALLOWED=NO build

# 或在 Xcode 中打开运行（Cmd+R）
open kaelShot.xcodeproj
```

### 运行单元测试

所有核心模块均为独立 Swift Package，可分别运行测试：

```bash
swift test --package-path Packages/SharedKit
swift test --package-path Packages/CaptureKit
swift test --package-path Packages/AnnotationKit
swift test --package-path Packages/EditorKit
swift test --package-path Packages/EffectsKit
swift test --package-path Packages/ExportKit
swift test --package-path Packages/HistoryKit
swift test --package-path Packages/ShareKit
swift test --package-path Packages/TranslationKit
```

---

## 模块化架构

```text
kaelShot/
├── App/
│   ├── Sources/
│   │   ├── kaelShotApp.swift        # @main 入口
│   │   ├── AppDelegate.swift        # 协调器、快捷键与 URL 路由
│   │   ├── MenuBar/                 # 菜单栏控制器
│   │   ├── Capture/                 # 选区 HUD、滚动截图 HUD、悬浮贴图
│   │   ├── ColorPicker/             # 原生屏幕取色器 & 11x11 像素放大镜
│   │   ├── AnnotationEditor/        # 标注编辑器、原位标注与截图美化
│   │   ├── Recording/               # 录屏流程与控制条
│   │   ├── Camera/                  # 摄像头画中画
│   │   ├── Editor/                  # 录屏时间线编辑器与合成导出
│   │   ├── OCR/                     # Vision OCR 与 Toast 提示
│   │   ├── Translation/             # 截图/划词/输入翻译
│   │   ├── History/                 # 持久化历史记录窗口
│   │   ├── QuickAccess/             # 快速操作浮窗
│   │   └── Preferences/             # 偏好设置（含快捷键与自动化 URL）
│   ├── Resources/                   # Info.plist、Assets、多语言 String Catalog
│   ├── Entitlements/                # kaelShot.entitlements
│   └── Tests/                       # App 宿主单元测试
├── Packages/                        # 12 个独立 Swift 6 SPM 模块
│   ├── SharedKit/                   # 设置、权限、文件命名、诊断、自动化 URL
│   ├── CaptureKit/                  # ScreenCaptureKit 封装 + 增强滚动拼接引擎
│   ├── AnnotationKit/               # 标注绘制模型与渲染
│   ├── OCRKit/                      # Vision OCR 引擎
│   ├── TranslationKit/              # 翻译服务模型
│   ├── RecordingKit/                # 录屏采集引擎
│   ├── CameraKit/                   # AVFoundation 摄像头采集
│   ├── EditorKit/                   # 录屏编辑、缩放与光标平滑
│   ├── EffectsKit/                  # 光标遥测、点击高亮、按键可视化
│   ├── ExportKit/                   # MP4 / GIF 合成导出
│   ├── HistoryKit/                  # 历史持久化与缩略图
│   └── ShareKit/                    # S3 兼容对象存储上传
├── project.yml                      # XcodeGen 工程描述
├── LICENSE                          # MIT 许可证
└── THIRD_PARTY_NOTICES.md           # 第三方开源组件许可与归属说明
```

---

## 开源致谢与许可证

**kaelShot** 采用 [MIT License](LICENSE) 开源，并整合/改编了以下优秀的开源项目（完整许可声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）：

- **[Capso](https://github.com/lzhgus/Capso)**（MIT）：核心 Swift 6 + SwiftUI/AppKit 模块化架构与 12 个基础 SPM 包
- **[ScrollSnap](https://github.com/Brkgng/ScrollSnap)**（MIT）：滚动截图多列像素重叠偏移校验、回滚跟踪与底部重绘刷新算法
- **[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)**（MIT）：macOS 可自定义全局快捷键
- **[Defaults](https://github.com/sindresorhus/Defaults)**（MIT）& **[LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern)**（MIT）：配置持久化与开机自启
- **[KeyCastr](https://github.com/keycastr/keycastr)**（BSD 3-Clause）：按键可视化格式化规则与事件监听方案
