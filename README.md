<div align="center">

<img src="docs/assets/logo.png" alt="Kael Shot Logo" width="128" height="128" />

# Kael Shot

**开源、原生的 macOS 智能截图、本地一键隐私打码、OpenAI 兼容 AI 视觉助手、SQLite FTS5 全文搜图与链式工作流工作台**

*A native, local-first, open-source macOS (Swift 6) capture, in-place annotation, on-device privacy redaction, QR/OCR/translation, OpenAI-compatible & Ollama AI vision workspace, SQLite FTS5 searchable history, scrolling capture, screen recording & extensible workflow/plugin workstation.*

[![Release](https://img.shields.io/github/v/release/KaelZhang321/kaelShot?label=Download%20DMG&color=22C55E&style=flat-square)](https://github.com/KaelZhang321/kaelShot/releases/latest)
[![Website](https://img.shields.io/badge/Website-GitHub%20Pages-6366F1.svg?style=flat-square)](https://kaelzhang321.github.io/kaelShot/)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E.svg?style=flat-square)](./LICENSE)
[![macOS](https://img.shields.io/badge/macOS-15.0%20--%2027+-38BDF8.svg?style=flat-square)](https://developer.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0%20%7C%2014%20Packages-F05138.svg?style=flat-square)](https://swift.org/)
[![Orca Plugin](https://img.shields.io/badge/Official%20Plugin-kaelshot--plugin--orca-818CF8.svg?style=flat-square)](https://github.com/KaelZhang321/kaelshot-plugin-orca)
[![爱发电](https://img.shields.io/badge/爱发电-支持作者-946CE6.svg?style=flat-square)](https://ifdian.net/a/kaelzhang)

<br/>

<img src="docs/screenshots/hero-banner.png" alt="Kael Shot v1.1 Overview" width="100%" />

<br/>

**[⬇️ 直接下载最新 DMG（v1.1.0 · Apple Silicon）](https://github.com/KaelZhang321/kaelShot/releases/latest/download/Kael-Shot-1.1.0-arm64.dmg)** &nbsp;·&nbsp; **[📦 前往 Releases 页面](https://github.com/KaelZhang321/kaelShot/releases/latest)** &nbsp;·&nbsp; **[🌐 访问项目官网](https://kaelzhang321.github.io/kaelShot/)** &nbsp;·&nbsp; **[❤️ 爱发电赞助](https://ifdian.net/a/kaelzhang)**

</div>

---

## 下载安装 / Download

| 版本 | 架构 | 最低系统 | 下载链接 |
| :--- | :--- | :--- | :--- |
| **v1.1.0 (Latest)** | `arm64` (Apple Silicon) | macOS 15.0+ (已验证至 macOS 27) | **[⬇️ Kael-Shot-1.1.0-arm64.dmg](https://github.com/KaelZhang321/kaelShot/releases/latest/download/Kael-Shot-1.1.0-arm64.dmg)** · [ZIP 绿色包](https://github.com/KaelZhang321/kaelShot/releases/latest/download/Kael-Shot-1.1.0-arm64.zip) · [全部版本 & SHA-256 校验](https://github.com/KaelZhang321/kaelShot/releases/latest) |

> **安装提示**：开源分发包未经过付费 Apple Developer 公证（Notarization）。若首次打开提示“无法验证开发者”或“文件已损坏”，将 `Kael Shot.app` 拖入 `/Applications` 后在终端执行一次：
> ```bash
> xattr -cr "/Applications/Kael Shot.app"
> ```
> 如需长期免重授系统隐私权限（屏幕录制 / 辅助功能），推荐使用仓库自带的 `./scripts/setup-local-signing.sh` 进行本地稳定签名构建。

---

## 界面预览 / Screenshots

> 以下截图均采用脱敏示例素材按 Kael Shot 真实深色设计规范（`#111318` / `#1C1F27` / Indigo `#6366F1`）渲染展示，确保开源仓库零隐私泄露。点击 [项目官网](https://kaelzhang321.github.io/kaelShot/#screenshots) 可交互放大预览。

<table>
  <tr>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/01-capture-hud.png" alt="All-in-One 全能截图与双工具栏" width="100%" /><br/>
      <b>1. All-in-One 全能双工具栏</b><br/>
      <sub>自定义排序底部栏 · 原位标注随选区同步拖拽</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/02-quick-access-qr.png" alt="Quick Access 浮层与二维码识别" width="100%" /><br/>
      <b>2. Quick Access &amp; 二维码秒解</b><br/>
      <sub>9 个单键快捷键 · 常驻锁定 · Vision 本地解析</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/03-ai-assistant.png" alt="AI 截图助手与多模态工作区" width="100%" /><br/>
      <b>3. AI 截图助手（OpenAI / Ollama）</b><br/>
      <sub>7 大内置 + 自定义模板 · 上传前打码 · 发到插件</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/04-privacy-redact.png" alt="本地一键智能隐私打码" width="100%" /><br/>
      <b>4. 100% 本地一键隐私打码</b><br/>
      <sub>8 类敏感信息按类开关 · IPv6 · 自定义敏感词</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/05-history-fts5.png" alt="SQLite FTS5 截图信息库" width="100%" /><br/>
      <b>5. SQLite FTS5 截图信息库</b><br/>
      <sub>图内文字/URL 全文搜图 · 多标签 · 批量插件</sub>
    </td>
    <td align="center" width="33.3%">
      <img src="docs/screenshots/06-workflows-plugins.png" alt="自动化工作流与存储治理" width="100%" /><br/>
      <b>6. 链式工作流 &amp; 存储治理</b><br/>
      <sub>追加 Markdown · Webhook · 独立快捷键 · 缩略图瘦身</sub>
    </td>
  </tr>
</table>

---

## 系统架构 / System Architecture

**Kael Shot** 基于 **Swift 6 + SwiftUI / AppKit** 与 **14 个独立 Swift Package** 构建，坚持「**本地优先、云端按需增强（Local-First, Cloud-Optional）**」架构：基础截图、原位标注、Vision OCR、二维码解析、隐私打码与 SQLite FTS5 检索全部在本地零上传完成；AI 多模态问答与对象存储上传仅在用户显式触发时执行，并支持上传前自动脱敏。

```mermaid
flowchart TD
    subgraph UI["App 表现层 · SwiftUI + AppKit (App/Sources)"]
        CaptureUI["全能截图 HUD &amp; 双工具栏<br/>原位标注 · 二维码弹窗 · 11×11 取色器"]
        QuickUI["Quick Access 快速浮层<br/>单键极速流 · 拖拽直发 · 悬浮贴图 Pin"]
        WorkUI["AI 侧边工作区 · FTS5 历史库<br/>链式工作流编辑器 · macOS 27 偏好设置"]
    end

    subgraph CaptureMedia["采集、标注与录屏引擎 (7 Packages)"]
        CaptureKit["CaptureKit<br/>ScreenCaptureKit + ScrollSnap 长截图"]
        AnnotationKit["AnnotationKit<br/>非破坏性矢量图层 · 马赛克 · Beautify"]
        RecordSuite["RecordingKit · CameraKit · EditorKit<br/>EffectsKit · ExportKit (MP4 / GIF)"]
    end

    subgraph Intelligence["端侧视觉与多模态 AI (3 Packages)"]
        OCRKit["OCRKit (100% On-Device)<br/>Apple Vision OCR · PrivacyDetector · BarcodeDetector"]
        AIKit["AIKit<br/>OpenAI 兼容 SSE / 本地 Ollama · 自定义 Prompt 模板"]
        TranslationKit["TranslationKit<br/>Apple 原生翻译 &amp; LLM 截图/划词翻译"]
    end

    subgraph StorageExt["存储、云分享与插件生态 (4 Packages)"]
        HistoryKit["HistoryKit (SQLite Schema v6)<br/>FTS5 全文检索 · 标签 · 来源 URL · 回收站 · 缩略图瘦身"]
        PluginKit["PluginKit (Manifest v1)<br/>executable / urlScheme / httpWebhook · Orca 插件"]
        ShareShared["ShareKit (S3 / R2 / COS / OSS)<br/>SharedKit (Keychain · TCC · Workflows · URL Scheme)"]
    end

    UI --> CaptureMedia & Intelligence & StorageExt
    CaptureUI --> AnnotationKit & OCRKit
    WorkUI --> AIKit & HistoryKit & PluginKit
    AIKit --> OCRKit
    HistoryKit --> OCRKit & ShareShared
```

---

## 核心特性（v1.1） / Key Features

### 1. All-in-One 全能截图、双工具栏与原位标注
- **高对比零抖动选区 & 双击即复制**：透明黑色遮罩 + 品牌紫/白双层选区边框，支持窗口自动吸附、固定比例锁定（`1:1` / `4:3` / `16:9` / 自定义）、方向键 `1px / 10px` 微调；拖拽移动选区时背景画面零抖动、零形变；支持**回车或鼠标双击截图区域直接复制**（并保留选择模式下双击文字标注重新编辑）。
- **双工具栏协同 & 常用功能自定义排序**：
  - **右侧矢量标注栏**：选择/移动、箭头、矩形、椭圆、画笔、荧光笔、步骤序号、文字（`Aa` 原位中英文输入）、马赛克/模糊、一键智能隐私打码、撤销/重做，完整悬停提示（Tooltip）与单次点击即时响应。
  - **底部高频操作栏**：复制、保存、贴图、OCR、翻译、二维码识别、AI 助手、取色、长截图、延时、固定工作流菜单；在 **设置 → 工具栏** 中可自由勾选与拖拽排序常用功能。
- **标注跟随选区同步移动**：在截图选区内绘制完成的直线、矩形、椭圆、文字等非破坏性图层，在调整拖拽选区位置时自动同步跟随移动。

### 2. Quick Access 快速浮层、全键盘单键与二维码解析
- **极速流转浮层**：截图完成即在屏幕角落弹出半透明玻璃浮层，默认自动复制剪贴板，支持悬停暂停自动收起、一键常驻锁定，以及直接拖拽截图到微信、飞书、Notion、Figma 或终端。
- **单键快捷流**：浮层聚焦时可直接按单键执行高频动作——`C` 复制 · `S` 保存 · `E` 标注 · `T` OCR · `R` 翻译 · `B` 隐私打码 · `A` AI 助手 · `P` 悬浮贴图 · `D` 删除 · `Esc` 关闭。
- **离线二维码 / 条码秒解**：工具栏与 Quick Access 均内置基于 Apple Vision 的 `BarcodeDetector`，本地自动识别二维码及常见条码，弹窗一键复制内容或直接用浏览器打开 URL。

### 3. 100% 本地一键智能隐私打码（`PrivacyDetector`）
- **零云端上传**：完全在端侧通过 Apple Vision 文本/人脸识别与精细正则引擎完成检测，绝不向外部发送原始截图。
- **8 大敏感信息按类开关**：手机号、邮箱地址、身份证号、银行卡号、**IPv4 / IPv6**、API 密钥 / Bearer Token / JWT、人脸头像，以及用户可在设置中自由维护的**自定义敏感词黑名单**。
- **非破坏性编辑 & AI 上传前防护**：自动生成的打码块作为独立矢量图层叠加，支持逐一选中调整或删除；同时可开启“发送给云端 AI 前自动执行本地隐私打码”。

### 4. AI 截图助手（OpenAI 兼容协议 & 本地 Ollama）
- **通用协议与隐私托管**：全面兼容 OpenAI、OpenRouter、DeepSeek、通义千问、智谱等 OpenAI 兼容接口及**本地 Ollama** 视觉模型；API Key 安全存放于 macOS Keychain。
- **内置 + 自定义 Prompt 模板**：内置 7 大高频场景模板（总结要点、双语精读、排查报错、解释代码、提取 Markdown 表格、提取待办、设计评审），并在 **设置 → AI** 中支持可视化增删改自定义模板。
- **多轮 SSE 流式工作区**：针对当前截图连续追问，每条 AI 回复均提供一键 **复制 / 导出 Markdown / 写入历史摘要 / 发送到插件（如 Orca Agent）**。

### 5. SQLite FTS5 截图信息库与存储治理（`HistoryKit` v6）
- **截图即知识**：自动采集主流浏览器（Safari / Chrome / Arc / Edge / Brave）当前标签页 **来源网页 URL**，后台静默增量执行本地 OCR，并写入 SQLite FTS5 全文索引，支持毫秒级搜索图内文字、网页网址、AI 摘要、备注与多标签。
- **管理中心与批量操作**：侧边栏集成全部、收藏、文件夹、AI 记录、云端分享、多标签筛选与 30 天回收站，支持“仅含 OCR / 仅已标注”过滤，以及多选批量 **移入文件夹 / 合并导出 PDF / 运行插件 / 移入回收站**。
- **云端链接撤销 & 存储瘦身**：支持对已上传至 S3 / R2 / COS / OSS 的记录一键撤销云端链接（保留本地原图）；设置页内置 **旧图 OCR 索引补建**、**清理 N 天前未收藏截图** 与 **仅保留缩略图瘦身**。

### 6. 链式自动化工作流、PluginKit v1 与官方 Orca 插件
- **After-Capture Workflows**：在设置中自由创建、编辑、排序并用剪贴板图片即时试跑多步骤流水线——支持串联 **智能隐私打码 → 本地 OCR → 翻译 → AI 模板处理 → 追加写入 Obsidian/本地 Markdown → 推送飞书/钉钉/自定义 Webhook → 执行外部插件 → 云端上传**。
- **灵活触发**：每条工作流可独立绑定**全局快捷键**（内置 macOS 系统快捷键冲突检测）、固定到**截图工具栏下拉菜单**，或设为截图后自动执行。
- **开放插件生态（PluginKit v1）**：支持 `executable` / `urlScheme` / `httpWebhook` 三种 Runner 与 Keychain 密钥托管；首个官方开源插件 **[kaelshot-plugin-orca](https://github.com/KaelZhang321/kaelshot-plugin-orca)** 可在应用内一键安装，实现截图或 AI 回答直连 Orca 中的 **Claude / Codex / Antigravity** Agent。

### 7. 增强长截图、录屏编辑、贴图与像素取色器
- **ScrollSnap 混合滚动长截图（免点开始 · 完成即自动复制）**：选定区域后直接开拍，滚动即刻拼接（随时可一键切换自动滚动），回车或点击「完成并复制」立刻写入剪贴板并弹出确认提示；融合 Apple Vision 配准与三列粗到细像素重叠校验、向上回滚防重复与懒加载底边刷新补帧。
- **录屏与内置视频编辑器**：MP4 / GIF 录制、系统音频 + 麦克风、4 种形态摄像头画中画（PiP）、时间线裁剪、光标平滑、按键可视化与智能缩放导出。
- **悬浮贴图（Pin） & 11×11 像素取色器**：截图或剪贴板（图片/文本/色值/文件）一键置顶贴图（缩放/透明度/穿透）；取色器支持 `HEX / RGB / HSL / SwiftUI` 实时切换与 `P` 键色卡贴图。
- **原生体验与多语言**：支持 12 种界面语言实时切换、独立或同步显隐菜单栏小熊猫图标与 Dock 图标、Beautify 渐变圆角阴影美化。

---

## 工程亮点与技术指标 / Engineering Highlights

| 维度 | 核心架构与实现要点 | 实际收益 |
| :--- | :--- | :--- |
| **选区与原位标注** | 透明点击测试画布 + 纯平移 `objectOffset = .zero` 同步 + `acceptsFirstMouse` | 移动选区零抖动、已绘标注同步跟随 |
| **隐私安全边界** | 100% 端侧 Apple Vision + 8 类正则/敏感词检测 + Keychain 密钥存储 + 上传前自动脱敏 | 敏感凭据与个人信息零明文外泄 |
| **滚动长截图引擎** | Vision 配准 + ScrollSnap 三列像素重叠校验 + 回滚状态跟踪 + 末帧补采 | 解决固定导航栏与懒加载错位断层 |
| **FTS5 信息库** | SQLite Schema v6 + FTS5 虚拟表 + 增量 OCR 补建 + 原图缩略图瘦身 | 毫秒级搜图内文字、网址与 AI 摘要 |
| **开发与分发签名** | 独立 `setup-local-signing.sh` 固定 CDHash + `package.sh` 全自动构建 DMG/ZIP | 自编译更新免反复重开屏幕录制权限 |

---

## 插件生态与开发规范（PluginKit v1）

### 官方开源插件：Send to Orca (`kaelshot-plugin-orca`)

> **仓库地址**：[https://github.com/KaelZhang321/kaelshot-plugin-orca](https://github.com/KaelZhang321/kaelshot-plugin-orca)

支持 `agentLaunch`（直连 Orca Claude / Codex / Antigravity）、`botMail` 与 `fileOpen` 三种模式。可在 **Kael Shot → 设置 → 插件** 点击一键安装，或命令行安装：

```bash
git clone https://github.com/KaelZhang321/kaelshot-plugin-orca.git
cd kaelshot-plugin-orca && ./install.sh
```

### 自定义插件规范（`manifest.json` v1）

插件放置于 `~/Library/Application Support/com.kaelzhang.kaelshot/plugins/<plugin-id>/`，支持 `executable`、`urlScheme`、`httpWebhook` 三种 Runner，支持模板变量 `{{imagePath}}`、`{{ocrText}}`、`{{appName}}`、`{{windowTitle}}`、`{{config.<key>}}` 及自动滚动 7 天收件箱，其中 `secret` 字段自动存入 macOS Keychain。

```json
{
  "schemaVersion": 1,
  "id": "com.example.kaelshot.plugin.demo",
  "name": "Send to Demo",
  "version": "1.0.0",
  "icon": "paperplane.fill",
  "triggers": ["quickAccess", "history", "postCapture"],
  "input": { "format": "png", "includeOCRText": true, "includeMetadata": true },
  "runner": {
    "type": "executable",
    "command": "./run.sh",
    "args": ["--image", "{{imagePath}}"],
    "timeoutSeconds": 20
  }
}
```

---

## 构建、签名与单元测试 / Build & Test

### 环境要求
- **macOS**：15.0+（已在 macOS 27 Apple Silicon 上完整验证）
- **Xcode**：16.0+（Swift 6）
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**：`brew install xcodegen`

### 本地稳定签名 & 一键打包（推荐）

```bash
git clone https://github.com/KaelZhang321/kaelShot.git
cd kaelShot

# 仅需执行一次：生成并信任本地证书 "kaelShot Local Signing"，免每次更新重授权限
./scripts/setup-local-signing.sh

# 一键构建 Release、自动稳定签名，产出 build/dist/Kael Shot.app、.dmg 与 .zip
./scripts/package.sh
```

### 日常开发 & 单元测试

```bash
# 生成 Xcode 工程并打开
xcodegen generate && open kaelShot.xcodeproj

# 运行核心 Swift Package 单元测试（覆盖 PrivacyDetector / AIKit / FTS5 / ScrollSnap / PluginKit 等）
for pkg in SharedKit CaptureKit AnnotationKit OCRKit AIKit EditorKit EffectsKit ExportKit HistoryKit ShareKit TranslationKit PluginKit; do
  swift test --package-path "Packages/$pkg"
done
```

---

## 自动化 URL 协议 / Automation URLs

在 **设置 → 通用 → 自动化 URL** 中开启后，可通过 Raycast、Alfred、Apple Shortcuts 或终端命令行直接调度 Kael Shot：

| 命令 URL | 动作 | 命令 URL | 动作 |
| :--- | :--- | :--- | :--- |
| `kaelshot://grab/all-in-one` | 打开全能截图 HUD | `kaelshot://grab/ocr` | 即时文字识别（OCR） |
| `kaelshot://grab/area` | 区域截图 | `kaelshot://grab/translate` | 截图翻译 |
| `kaelshot://grab/fullscreen` | 全屏截图 | `kaelshot://grab/translate-selection` | 划词翻译 |
| `kaelshot://grab/window` | 窗口截图 | `kaelshot://grab/color-picker` | 启动屏幕像素取色器 |
| `kaelshot://grab/scrolling` | 滚动长截图 | `kaelshot://grab/pin` | 剪贴板一键贴图 |
| `kaelshot://grab/clipboard` | 区域截图并复制剪贴板 | `kaelshot://grab/record` | 区域录屏 |
| `kaelshot://grab/annotate` | 区域截图并进入标注 | `kaelshot://grab/record-fullscreen` | 全屏录屏 |
| `kaelshot://grab/area-and-pin` | 区域截图并悬浮贴图 | `kaelshot://grab/history` | 打开 FTS5 截图信息库 |

---

## 代码目录结构 / Project Structure

当前工程包含 **423 个原生 Swift 文件**（含 **94 个测试文件**）与 **14 个独立 Swift 6 Package**：

```text
kaelShot/
├── App/
│   ├── Sources/
│   │   ├── kaelShotApp.swift        # @main 入口与 12 语言环境初始化
│   │   ├── AppDelegate.swift        # 协调器装配、全局快捷键、Workflows & Automation URL
│   │   ├── Capture/                 # 全能双工具栏 HUD、原位标注、长截图、贴图、二维码弹窗
│   │   ├── QuickAccess/             # 单键快速浮窗、拖拽导出与堆叠管理
│   │   ├── AI/                      # AI 侧边工作区、流式 SSE 协调器与插件直连
│   │   ├── Workflows/               # 链式自动化工作流执行引擎（Markdown / Webhook / 插件）
│   │   ├── History/                 # SQLite FTS5 截图信息库、浏览器 URL 采集与批量管理
│   │   ├── AnnotationEditor/        # 独立标注编辑器与 Beautify GPU 美化
│   │   ├── ColorPicker/             # 11×11 像素放大镜取色器
│   │   ├── OCR/ & Translation/      # Vision OCR、隐私打码与多引擎翻译
│   │   ├── Recording/ & Camera/ & Editor/ # MP4/GIF 录屏、摄像头 PiP 与时间线视频编辑
│   │   ├── Plugins/                 # PluginCoordinator（安装、配置、执行与收件箱）
│   │   └── Preferences/             # macOS 27 原生风格设置中心（含系统快捷键冲突检测）
│   └── Resources/                   # Info.plist、Assets（小熊猫图标）、12 语言 String Catalog
├── Packages/                        # 14 个独立 Swift 6 SPM 模块
│   ├── SharedKit/                   # 设置、工作流模型、TCC 权限、Keychain、Automation URL
│   ├── CaptureKit/                  # ScreenCaptureKit + 增强 ScrollSnap 拼接引擎
│   ├── AnnotationKit/               # 非破坏性矢量标注与马赛克/模糊管线
│   ├── OCRKit/                      # Apple Vision OCR、PrivacyDetector 与 BarcodeDetector
│   ├── AIKit/                       # OpenAI 兼容 & Ollama 多模态 SSE 客户端与 Prompt 模板
│   ├── TranslationKit/              # Apple 原生与 LLM 翻译适配器
│   ├── HistoryKit/                  # SQLite Schema v6（FTS5、标签、URL、回收站、缩略图瘦身）
│   ├── PluginKit/                   # Manifest v1 规范、注册表、Keychain 配置与 Runners
│   ├── ShareKit/                    # S3 / Cloudflare R2 / 腾讯云 COS / 阿里云 OSS
│   └── RecordingKit · CameraKit · EditorKit · EffectsKit · ExportKit
├── scripts/                         # setup-local-signing.sh 与 package.sh 一键打包脚本
├── docs/                            # GitHub Pages 官网（index.html）与脱敏高清展示图
├── project.yml                      # XcodeGen 工程描述文件
├── LICENSE                          # MIT 许可证
└── THIRD_PARTY_NOTICES.md           # 第三方开源组件许可与归属声明
```

---

## 赞助与支持 / Support & Sponsor

**Kael Shot** 基于 MIT License 永久免费开源，**不包含任何广告、付费订阅墙、账号强制登录或追踪遥测**。如果你觉得这款工具显著提升了你的 macOS 截图与 AI 工作流效率，欢迎通过以下任意方式支持持续维护：

- ⭐ **点亮 Star / 分享推荐**：给仓库点一颗 Star，或分享给同为开发者/设计师的朋友；
- 🐛 **提交反馈 / 参与共建**：在 Issues 提交 Bug 报告、功能建议，或开发新的 PluginKit 插件；
- ☕ **爱发电请作者喝杯咖啡**（支持微信支付 / 支付宝，无需额外注册即可赞助）：

<a href="https://ifdian.net/a/kaelzhang" target="_blank">
  <img src="https://img.shields.io/badge/爱发电%20Afdian-赞助支持%20Kael%20Shot-946CE6?style=for-the-badge&logo=buymeacoffee&logoColor=white" alt="在爱发电支持 Kael Shot" />
</a>

> 也可以点击本仓库顶部或右侧栏的 **❤️ Sponsor** 按钮直达赞助页：`https://ifdian.net/a/kaelzhang`。所有赞助均完全自愿，感谢每一位支持者！

---

## 开源致谢、免责声明与许可证 / Credits & License

1. **本地优先与隐私边界**：基础截图、标注、OCR、二维码识别、智能隐私打码与 FTS5 历史检索全部在本地运行；当你主动配置并触发云端 AI（OpenAI 兼容接口）或对象存储分享时，数据直接发往你自行配置的端点，本项目不经过、也不运营任何中转服务器。
2. **开源致谢**：Kael Shot 采用 **[MIT License](./LICENSE)** 开源，并整合或致敬了以下优秀开源项目（完整声明请见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)）：
   - **[Capso](https://github.com/lzhgus/Capso)**（MIT）：核心 Swift 6 + SwiftUI / AppKit 模块化基础架构
   - **[ScrollSnap](https://github.com/Brkgng/ScrollSnap)**（MIT）：滚动长截图三列像素重叠偏移校验、回滚跟踪与底部重绘刷新算法
   - **[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)**（MIT）：macOS 可自定义全局快捷键
   - **[Defaults](https://github.com/sindresorhus/Defaults)**（MIT）& **[LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern)**（MIT）：类型安全配置存储与开机自启
   - **[KeyCastr](https://github.com/keycastr/keycastr)**（BSD 3-Clause）：按键可视化格式化规则与事件监听方案
   - **[kaelshot-plugin-orca](https://github.com/KaelZhang321/kaelshot-plugin-orca)**（MIT）：Kael Shot 官方开源 Orca 集成插件
