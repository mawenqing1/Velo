# Velo

Velo 是一个面向 macOS 的原生效率启动器，使用 Swift、SwiftUI 与 AppKit 构建。它将应用启动、文件检索、剪贴板管理、文本片段、实时计算、终端命令与 AI Skills 调用整合到一个轻量、键盘优先的界面中。

## 特性

### 应用启动与全局检索

- **应用启动与中文拼音检索**：输入 `wx` 直接定位微信、输入 `bwl` 定位备忘录；自动记忆使用频率并动态调整排序。
- **文件与目录浏览**：输入 `~/` 或 `/Applications`、`/Users` 等路径浏览目录，`find ` / `open ` 调用 Spotlight `mdfind` 快速搜索文件；`Tab` 进入目录或补全 Skill。输入单个 `/` 进入 Skills 模式。
- **实时计算与开发转换**：支持四则运算、括号、幂、三角函数、百分比，以及 `1024 mb to gb`、`100c to f`、`0xFF`、`#ff8800`、`ts`、Unix 时间戳互转。
- **网页与 URL**：支持 `g`、`bd`、`gh`、`so`、`zh`、`b`、`yt` 等搜索前缀与自定义搜索引擎，也可直接输入网址打开。
- **模式切换与动态提示**：提供全部 / Skills / 剪贴板 / 片段 / 项目 / 文件 / 进程 / 终端模式；输入 `!` 可绕过关键字前缀强制走综合检索，避免前缀冲突。
- **模糊匹配**：支持英文、中文与拼音全拼/首字母匹配，结果按匹配度与使用频率综合排序。

### AI Skills

- 自动扫描 `~/.gemini/config/skills`、`~/.agents/skills`、`~/.gemini/antigravity/builtin/skills`、`~/.claude/skills`、`~/.codex/skills`、`~/.cursor/skills` 及自定义目录。
- 输入 `/`、`sk ` 进入 Skills 模式，或在主搜索框直接搜索 Skill 名称与描述。
- 自动识别 `scripts/` 下的 `.py`、`.sh`、`.js`、`.ts` 脚本以及 Python `argparse` 子命令；可在右侧面板填写参数、点击运行并实时查看流式输出。
- 自动探测本机 AI CLI（`claude`、`codex`、`gemini`、`agy`、`codebuddy`、`qoderclicn`、`dsh`、`ollama`、`teamai`），支持一键调用或复制完整 Prompt。
- 支持置顶常用 Skill、查看 `SKILL.md` 摘要、在访达或终端打开 Skill 目录。

### 剪贴板与文本片段

- **剪贴板历史（`cb`）**：持久化保存最近 300 条文本、链接、代码、颜色、图片与文件记录，支持搜索、置顶、删除。
- **快捷操作**：`⌘⌫` 删除选中条目，`⌘P` 置顶/取消置顶；`⏎` 粘贴到前台应用，`⌘⏎` 仅复制。授权辅助功能后支持自动粘贴。
- **文本片段（`sn`）**：支持 `{date}`、`{time}`、`{datetime}`、`{uuid}`、`{timestamp}`、`{timestamp_ms}`、`{clipboard}` 动态占位符。

### 工作流与翻译

- **Workflow 兼容导入**：支持扫描本机或导入 `.alfredworkflow` 工作流包，解析 `info.plist` 中的 Keyword / Script Filter / Script 动作，注入工作流变量与位置参数。
- **实时 Script Filter**：输入命中关键字后自动防抖执行并实时刷新结果；支持解析 JSON 结果列表、图标、动作参数与音标/读音项。
- **翻译增强**：对翻译类 Script Filter 工作流补充多候选翻译、词典释义与音标信息，并支持点击喇叭或按 `⌥⏎` 朗读发音。
- **独立执行隔离**：实时工作流拥有独立执行器，不会打断正在运行的 Skill、终端命令或用户任务。

### 终端与系统命令

- **内置终端（`>`）**：在启动器内直接执行 Shell 命令并实时查看输出，自动清理 ANSI 控制码并支持自动跟随滚动。
- **系统命令**：`lock`、`sleep`、`darkmode`、`trash`、`mute`、`screenshot`、`hideall`、`restart_finder`、`restart_dock`、`ip`、`logout`、`restart`、`shutdown` 等。
- **进程管理**：`kill ` 搜索进程并按 CPU/内存排序，确认后安全结束进程。
- **词典查询**：`def ` 查询系统词典释义。

### 界面与主题

- 原生毛玻璃窗口与四套主题：暗夜毛玻璃、纯净浅色、极客终端、翡翠森林。
- 双栏布局：左侧结果列表，右侧实时预览 / 详情 / Skill 执行台 / 终端输出抽屉。
- 全局 HUD 提示：面板隐藏后仍能看到复制、执行结果与错误反馈。
- 原生多标签设置中心：快捷键、Skills、网页搜索、片段、剪贴板、工作流、外观与权限状态。

## 快捷键

| 按键 | 作用 |
| --- | --- |
| `⌥Space` | 唤起 / 隐藏主面板 |
| `⌥⌘V` | 直达剪贴板历史 |
| `↑` / `↓` / `⌃P` / `⌃N` | 上下选择 |
| `⏎` | 主操作（打开 / 运行 / 复制粘贴） |
| `⌘⏎` | 次操作（访达显示 / 仅复制 / 打开文档） |
| `Tab` | 补全 Skill 或进入目录 |
| `⌘K` | 打开动作菜单 |
| `⌘1` ~ `⌘9` | 直达前 9 条结果 |
| `⌘⌫` | 删除选中的剪贴板条目 |
| `⌘P` | 置顶 / 取消置顶选中的剪贴板条目 |
| `⌘C` | 复制选中项内容（工作流结果 / 计算结果 / 剪贴板 / 路径 / 词典释义） |
| `⌥⏎` | 播放选中的读音 |
| `⌘,` | 打开设置 |
| `Esc` | 分级返回（目录浏览时逐级返回上级）/ 隐藏面板 |

## 系统要求

- macOS 14 或更高版本
- Swift 6 工具链（当前以 Swift 5 语言模式编译）/ Xcode 16 或更新版本
- 自动粘贴功能需要「辅助功能」权限；系统命令与截图可能需要「自动化」或「屏幕录制」权限

## 构建与运行

```bash
chmod +x scripts/build_app.sh scripts/install.sh
./scripts/build_app.sh
open ./Velo.app
```

安装到 `/Applications`（会先退出正在运行的 Velo，再用 `ditto` 覆盖）：

```bash
./scripts/install.sh
```

可选环境变量：

- `VELO_UNIVERSAL=1`：构建 arm64 + x86_64 通用二进制。
- `CODESIGN_IDENTITY="Developer ID Application: ..."`：使用正式证书签名；未指定时使用 Ad-hoc 签名。
- `NOTARY_PROFILE=<notarytool profile>`：配合正式证书提交公证并装订票据。

首次使用自动粘贴时，请在「系统设置 → 隐私与安全性 → 辅助功能」中为 Velo 授权。若之前安装过旧版且状态未刷新，可移除旧条目后重新添加 `/Applications/Velo.app`。

## 数据与隐私

- 设置、剪贴板历史、片段、使用频率、Skill 运行记录与工作流配置保存在 `~/Library/Application Support/Velo/`（包含 `clipboard.json`、`clipboard_images/`、`skill_history.json`、`workflows/` 等）。
- 剪贴板历史、Skill 运行记录等敏感文件以 `0600` 权限保存并标记不参与备份，目录权限为 `0700`。
- 剪贴板历史仅保存在本地；系统密码管理器标记为 Concealed / Transient 的内容会被忽略。
- 翻译、词典与发音功能会按需请求有道公开接口；其余检索、计算与命令执行均在本地完成。
- 导入的工作流按其脚本逻辑运行，请仅导入可信来源的工作流包。

## 项目结构

```text
Sources/
├── Velo/                  # 应用入口
└── VeloCore/
    ├── App/               # 应用生命周期、全局热键、状态机
    ├── Models/            # 数据模型与本地持久化
    ├── Services/          # 搜索、剪贴板、Skill/工作流执行、翻译与读音服务
    └── Views/             # 主面板、详情面板、设置页与 HUD 组件
Tests/VeloTests/           # 单元测试
scripts/                   # 构建、打包与安装脚本
```

## 许可证

[MIT](LICENSE)

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交前建议：

1. 使用 `swift build` 确认编译通过。
2. 针对新增逻辑补充测试或说明验证方式。
3. 保持提交聚焦，一个 PR 尽量只解决一个问题。

欢迎 Star、Fork 与分享你的使用体验。
