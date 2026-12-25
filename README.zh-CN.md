<div align="center">

<img src=".github/assets/readme/logo.webp" width="116" alt="SkillDeck 标志：三张叠在一起的卡牌，最前面一张印着字母 S">

# SkillDeck

**桌面端 Agent Skills 管理器**

Skill 装一次，每个 Agent 都能用。

<a href="https://skilldeck.cc/download/macos"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/download-macos-zh-dark.webp"><img src=".github/assets/readme/download-macos-zh-light.webp" height="60" alt="下载 macOS 版"></picture></a><a href="https://skilldeck.cc/download/windows"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/download-windows-zh-dark.webp"><img src=".github/assets/readme/download-windows-zh-light.webp" height="60" alt="下载 Windows 版"></picture></a>

免费开源 · [Intel Mac 版](https://skilldeck.cc/download/macos-intel) · [官网](https://skilldeck.cc) · [命令行](#命令行) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/hero-zh-dark.webp">
  <img src=".github/assets/readme/hero-zh-light.webp" alt="SkillDeck 的 Skill 库：以卡片展示已安装的 Skill，带有个人标签、收藏、可用更新，以及启用它的 Agent 数量">
</picture>

</div>

Claude Code、Codex、Cursor、Gemini CLI 和 GitHub Copilot 各有各的 Skill 目录。SkillDeck 把它们收进同一个库：从各处收集 Skill，好好读一遍，再给需要的 Agent 打开。

## 粘贴来源，挑你要的

粘贴 GitHub 仓库、本地文件夹，或 README 里的 `npx skills add` 命令，SkillDeck 会列出其中所有 Skill，由你选择安装哪些。粘贴的命令只用来解析来源和选项，不会被执行。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/install-zh-dark.webp">
  <img src=".github/assets/readme/install-zh-light.webp" alt="「添加 Skill」窗口列出 GitHub 仓库中找到的 Skill，可以勾选要安装的项目">
</picture>

## 一个 Skill，所有 Agent

拨动开关，就能给某个 Agent 启用或停用 Skill。可以全局启用，也可以只用于一个项目，文件该放在哪里由 SkillDeck 处理。常用 Agent 开箱即用，其他工具可以添加自定义路径。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/agents-zh-dark.webp">
  <img src=".github/assets/readme/agents-zh-light.webp" alt="Skill 设置页：显示 Git 来源，以及 Claude Code、Codex、OpenCode、GitHub Copilot、Cursor 和 Gemini CLI 各自的开关">
</picture>

## 先读懂，再交给 Agent

Skill 是 Agent 会照着做的指令，值得先认真读一遍。SkillDeck 把 `SKILL.md` 排成清晰的文档，还能用你配置的服务翻译成中文。译文单独保存，原文件一个字都不会改。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/detail-zh-dark.webp">
  <img src=".github/assets/readme/detail-zh-light.webp" alt="翻译成中文的 SKILL.md，排版为带有描述、标题和代码块的文档">
</picture>

## 这副牌里还有

- **接管已有的 Skill。** 找出 Agent 目录里已经装好的 Skill，统一管理。遇到内容不同的副本，由你决定保留哪一份。
- **放心更新，不丢修改。** 查看哪些 Skill 的来源有变化，更新一个或全部。草稿、合并、冲突处理和版本历史会保护你的修改。
- **井井有条。** 搜索、收藏、备注和彩色标签；支持浅色与深色，中文与英文。
- **让 Agent 帮忙。** `skilldeck` 命令操作的是同一个库。删除 Skill 或更换来源，仍要你在 App 里批准。

## 开始使用

1. **下载** [macOS 版](https://skilldeck.cc/download/macos)、[Intel Mac 版](https://skilldeck.cc/download/macos-intel)或 [Windows 版](https://skilldeck.cc/download/windows)。
2. **收集**：从来源添加 Skill，或接管 Agent 目录里已有的 Skill。
3. **启用**：给需要的 Agent 打开，可以全局启用，也可以只用于一个项目。
4. **维护**：来源有变化时，在「更新」页更新。

> [!TIP]
> **停用不等于删除。** 停用后，Skill 会从 Agent 的目录移除，但仍留在库里，随时可以重新启用。共用同一个 Skill 目录的 Agent 会共享启用状态。

## 本地优先，修改有边界

- **工作区在本机**：Skill 内容、版本历史、收藏、标签和笔记由本地工作区管理；当前不提供云同步或团队工作区。
- **草稿不直接生效**：未发布的编辑不会改变 Agent 正在使用的版本。「发布」指应用到本地，不会推送到来源仓库；同一 Skill 的所有激活使用同一个已发布版本。
- **更新保留控制权**：检查更新不会自动应用；发生合并冲突时，保留当前生效版本，等待你处理。
- **变更可恢复**：安装、发布、更新和删除通过带有事务记录与恢复机制的工作区操作执行，而不是直接覆盖一组目录。
- **翻译不改原文**：网络翻译需要明确操作和配置，会将选定内容发送到所配置的服务；凭据由平台安全存储保管，译文缓存独立于 Skill 内容。

> [!IMPORTANT]
> SkillDeck 的工作区引擎不会执行 Skill 内容，但这不代表导入的指令或脚本可信。请在交给 Agent 使用前审阅来源和内容。删除 Skill、替换来源等操作具有破坏性，不能把版本历史当作独立备份。

## 命令行

在 App 的 **设置 → 命令行** 中检查命令行工具状态，并按提示配置 `PATH`。工具可用后：

```sh
skilldeck help
skilldeck status
skilldeck list --all
skilldeck list --favorite --json
skilldeck update --all --check
```

最后一条命令只检查更新，不应用更新。完整参数以 `skilldeck help <command>` 为准。

CLI 是桌面 App 的本地客户端，**不是独立的工作区引擎**。管理命令需要 App 运行；CLI 会尝试启动已安装的 App，也可用 `--no-launch` 禁止自动启动。`help` 和 `version` 不需要连接 App。

删除和替换来源等请求需要在 App 中批准，不能靠命令行参数跳过。不要在 App 运行时另起进程直接打开同一个 Workspace。

## 从源码运行

### 准备环境

使用 **Flutter 3.50.0 / Dart 3.14.0**，并安装对应平台的 Flutter 桌面开发工具链。先运行 `flutter doctor -v` 检查环境。

| 平台 | 构建依赖 |
| --- | --- |
| macOS | Xcode 及命令行工具、CocoaPods；原生构建工具 `clang`、`cmake`、`ninja`、`pkg-config` |
| Windows | Visual Studio 的 **Desktop development with C++** 工作负载、Windows SDK 和 C++ CMake tools；原生构建使用 Visual Studio 提供的 MSVC、CMake 与 Ninja，不要求 Unix 的 `clang` / `pkg-config` |

依赖解析还需要 Git 和网络连接。工作区会通过 Native Assets 编译仓库内固定版本的 libgit2，首次构建可能较慢。Linux 支持限于底层 `skills_workspace` 包，不是桌面 App 的发布目标。

### 启动桌面 App

在仓库根目录执行：

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos
```

Windows 将最后一行替换为 `flutter run -d windows`。保留已提交的依赖锁文件，不需要私有 UI 仓库或本机路径覆盖。

普通开发运行**不需要 `debug.json`、签名密钥或其他私有配置**。未设置 `SKILLDECK_UPDATE_FEED_URL` 时，App 自更新保持关闭。若自行配置更新源，只传入非秘密配置；不要把服务凭据写入源码或 `--dart-define`。

### 使用源码版 CLI

先保持桌面 App 运行，再从仓库根目录打开另一个终端：

```sh
cd packages/skilldeck_cli
dart pub get --enforce-lockfile
dart run bin/skilldeck.dart help
dart run bin/skilldeck.dart status --no-launch
```

### 检查修改

App（在 `skilldeck-app/` 中）：

```sh
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos --no-pub
flutter test --no-pub
```

工作区引擎（在 `packages/skills_workspace/` 中）：

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test -j 1
dart test -j 1 integration_test
```

`-j 1` 用于避免原生编译与并行测试争用内存。翻译包使用 `flutter test` 而非 `dart test`，并另行保持 Flutter 3.29.3 兼容性。

<details>
<summary>持续集成与版本细节</summary>

CI 按组件路径触发。PR 在 Linux 上执行快速检查（格式、严格分析、完整单元测试，以及 Workspace 代码生成和原生集成测试）。推送到 `main` 后增加 macOS arm64（`macos-15`）、Windows x64（`windows-2022`）及 Linux x64（`ubuntu-24.04`）验证。App 桌面 E2E 仅在 macOS 和 Windows 执行；Linux App 检查只覆盖单元测试与静态分析，不是交付目标。Workspace 桌面集成测试也会在 Linux 虚拟显示环境运行。macOS Intel 验证仍延期。

SDK 固定为 Flutter **3.50.0 / Dart 3.14.0**。翻译包及示例还会在 Flutter **3.29.3** 上分析、测试，并构建 Linux Debug 示例。主分支验证包含 Workspace 的 85% 覆盖率门槛、原生 ABI 检查，以及翻译示例的三平台 Debug 构建。

Workspace 和 App 工作流可在 Actions 页面手动选择 `quick` 或 `merge`；CLI 和翻译工作流的手动运行会验证全部支持的平台。**没有标签触发的发行构建、发行签名、公证、部署或发布任务**，也不需要私有 UI 凭证。macOS 测试仅使用本地 ad-hoc Debug 签名。过期 PR 运行会取消，主分支运行不会取消。不上传构建产物或私有日志。

可离线运行 `ruby .github/tests/workflow_policy_test.rb` 检查工作流策略，使用 `actionlint .github/workflows/*.yml` 检查工作流语法。标准 runner 架构见 [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)。

</details>

## 项目结构

| 路径 | 职责 |
| --- | --- |
| [`skilldeck-app/`](skilldeck-app/) | Flutter 桌面 App：界面、设置、工作区编排与本地命令服务 |
| [`packages/skills_workspace/`](packages/skills_workspace/) | 事务型 Skill 生命周期、激活、SQLite 元数据及原生 Git 版本引擎 |
| [`packages/skills_translation/`](packages/skills_translation/) | 独立的 Markdown 翻译与内容寻址缓存 |
| [`packages/skilldeck_cli/`](packages/skilldeck_cli/) | `skilldeck` CLI 及 App 本地通信协议 |
| [`release/`](release/)、[`tool/`](tool/) | 构建与发布辅助工具；发布仍需单独配置签名和分发环境 |

理解模块边界可从 [Context Map](CONTEXT-MAP.md) 开始；工作区的术语与行为约束见 [Skill Workspace](CONTEXT.md)。

## 许可证

SkillDeck 是自由软件，采用 [GPL-3.0-or-later](LICENSE) 许可证。提交 PR 前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。截图中的 Skill 来自公开仓库 [anthropics/skills](https://github.com/anthropics/skills)、[vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills) 和 [obra/superpowers](https://github.com/obra/superpowers)，版权归各自作者所有。
