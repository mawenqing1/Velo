# Velo

基于原生 Swift + SwiftUI + AppKit 打造的 macOS 效率启动器，参考本机 `Alfred 5.0` 的全部核心能力，并新增 **AI Skill 直接发现与执行**、**双栏实时预览/终端抽屉**、**中文拼音检索** 与 **Alfred Workflow 兼容导入**。

## 核心能力

- **全局热键**：默认 `⌥Space` 唤起主面板，`⌥⌘V` 直达剪贴板历史（可在设置中录制修改）。
- **AI Skills 直连调用（核心增强）**：
  - 自动扫描 `~/.gemini/config/skills`、`~/.agents/skills`、`~/.gemini/antigravity/builtin/skills`、`~/.claude/skills`、`~/.codex/skills`、`~/.cursor/skills` 及自定义目录。
  - 输入 `/` 或 `sk ` 进入 Skills 中心，或在主搜索框直接搜 Skill 名称/中文描述。
  - 自动识别 `scripts/` 下的 `.py`/`.sh`/`.js`/`.ts` 脚本及 Python `argparse` 子命令，支持右侧表单直接填写参数、点击运行并在启动器内**流式查看 stdout/stderr 输出**。
  - 自动探测本机 AI CLI（`claude` / `codex` / `gemini` / `agy` / `codebuddy` / `qoderclicn` / `dsh` / `ollama` / `teamai`），一键调用或复制完整 Prompt。
- **应用启动与中文拼音**：`wx` → 微信、`bwl` → 备忘录，自动记忆使用频率加权排序。
- **文件检索与目录浏览**：`~/` 或 `/` 直接浏览目录，`find ` / `open ` 走 Spotlight `mdfind` 秒搜；`⇥` 进入目录。
- **实时计算与开发转换**：四则/括号/幂/三角函数/百分比、`1024 mb to gb`、`100c to f`、`0xFF`、`#ff8800`、`ts`、Unix 时间戳互转。
- **剪贴板历史 (`cb`)**：自动监听并持久化最近 300 条文本/链接/代码/颜色/图片/文件，支持置顶、删除、`⌘⌫` 快捷删除、`⌘P` 快捷置顶与自动粘贴。
- **文本片段 (`sn`)**：内置 `{date}` `{time}` `{datetime}` `{uuid}` `{timestamp}` `{clipboard}` 动态占位符。
- **模式切换条与动态提示**：搜索框下方提供全部 / Skills / 剪贴板 / 片段 / 项目 / 文件 / 进程 / 终端模式切换；输入 `!` 可绕过关键字前缀强制走综合检索（解决 `code`、`sk`、`def` 等前缀冲突）。
- **内置终端 (`>`)**：直接执行 Shell 命令并实时查看输出（自动剥离 ANSI 控制码、自动跟随滚动）。
- **网页搜索与 URL 直达**：支持 `g` / `bd` / `gh` / `so` / `zh` / `b` / `yt` 与自定义搜索引擎。
- **系统命令与进程管理**：`lock` / `sleep` / `darkmode` / `trash` / `mute` / `screenshot` / `ip` / `kill <进程>`，执行后回报真实结果与失败原因。
- **Alfred 5 Workflow 兼容**：支持从本机 Alfred 扫描或导入 `.alfredworkflow` 包（解析 `info.plist`），Script Filter 输出会解析为可选项供二次选择执行。
- **四套原生毛玻璃主题**：暗夜毛玻璃、纯净浅色、极客终端、翡翠森林。

## 快捷键

| 按键 | 作用 |
| --- | --- |
| `⌥Space` | 唤起 / 隐藏主面板 |
| `⌥⌘V` | 直达剪贴板历史 |
| `↑` / `↓` / `⌃P` / `⌃N` | 上下选择 |
| `⏎` | 主操作（打开 / 运行 / 复制粘贴） |
| `⌘⏎` | 次操作（访达显示 / 打开 `SKILL.md` / 仅复制） |
| `⇥` | 补全 Skill 或进入目录 |
| `⌘K` | 打开动作菜单 |
| `⌘1` ~ `⌘9` | 直达前 9 条结果 |
| `⌘⌫` | 删除选中的剪贴板条目 |
| `⌘P` | 置顶 / 取消置顶选中的剪贴板条目 |
| `⌘,` | 打开设置 |
| `Esc` | 分级返回（目录浏览时逐级返回上级）/ 隐藏 |

## 构建与运行

```bash
chmod +x scripts/build_app.sh scripts/install.sh
./scripts/build_app.sh
open ./Velo.app
```

安装到 `/Applications`：

```bash
./scripts/install.sh
```
