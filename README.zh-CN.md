<div align="center">

<a href="https://skilldeck.cc"><img src=".github/assets/readme/hero-zh.webp" width="100%" alt="SkillDeck：所有 Agent Skills，一处轻松管理" /></a>

<br />

[![版本](https://img.shields.io/github/v/release/Feiyu-Liu/SkillDeck?style=flat-square&label=版本&labelColor=1e1e1e&color=ee5a24)](https://github.com/Feiyu-Liu/SkillDeck/releases/latest)
[![平台](https://img.shields.io/badge/macOS_%7C_Windows-1e1e1e?style=flat-square)](#下载)
[![许可证](https://img.shields.io/badge/GPL--3.0-1e1e1e?style=flat-square)](LICENSE)

[English](README.md) · **简体中文**

**[官网](https://skilldeck.cc)** · **[下载](#下载)** · **[命令行](#让-agent-帮你管理)** · **[更新日志](https://skilldeck.cc/changelog)** · **[参与开发](DEVELOPMENT.zh-CN.md)**

</div>

SkillDeck 是免费、开源的 Agent Skills 桌面管理器。每个 Agent 都有自己的 Skill 目录，同一个 Skill 往往要到处复制，更新时也容易漏掉。SkillDeck 把它们收进一个工作区：安装一次，给需要的 Agent 启用，再跟着上游更新。

## 三步上手

<p><img src=".github/assets/readme/steps-zh.webp" width="100%" alt="三步：粘贴来源，选择 Agent，跟着上游更新" /></p>

1. **粘贴来源。** GitHub 仓库、本地文件夹，或者 README 里那行 `npx skills add`。先看里面有哪些 Skill，再选要装的。粘贴的命令只用来解析来源，不会执行。
2. **选择 Agent。** 全局启用，或者只在某个项目里启用。文件该放在哪里，SkillDeck 替你处理。
3. **跟着上游更新。** 来源有改动时，在「更新」页单个更新或一次全部更新。你在本地做的修改会保留。

## 支持你在用的 Agent

<p><img src=".github/assets/readme/agents.webp" width="720" alt="Claude Code、Codex、Cursor、Gemini CLI、GitHub Copilot、Windsurf、OpenCode、Kiro、Cline、Trae、Goose、Qwen Code 等" /></p>

内置 81 种 Agent，包括 Claude Code、Codex、Cursor、Gemini CLI 和 GitHub Copilot。用的不在其中？添加一个自定义路径就能接入。

## 不只是安装

<table>
<tr>
<td width="50%" valign="top">

**接入已有的 Skills**

发现 Agent 目录里已经装好的 Skills，纳入统一管理。内容不同的副本由你决定保留哪一份，不会直接覆盖。

</td>
<td width="50%" valign="top">

**用中文读 Skill**

把 `SKILL.md` 翻译后与原文对照阅读。译文单独缓存，Agent 用的内容不变。翻译使用你自己配置的服务。

</td>
</tr>
<tr>
<td width="50%" valign="top">

**放心修改**

先写草稿，发布后才生效。上游更新会和你的修改合并，有冲突时保留当前版本，等你处理。每个版本都有记录。

</td>
<td width="50%" valign="top">

**随手整理**

搜索、收藏、笔记和个人标签。停用一个 Skill 不会删除它，需要时再打开。

</td>
</tr>
</table>

## 让 Agent 帮你管理

<p><img src=".github/assets/readme/cli-zh.webp" width="100%" alt="Agent 通过命令行请求删除两个 Skill，SkillDeck 等待你批准" /></p>

`skilldeck` 命令行和桌面界面共用同一个工作区。Claude Code、Codex 等 Agent 可以用它查询、安装、启用和更新 Skills。删除和替换来源必须由你在 App 里批准，没有命令行参数可以跳过。

```sh
skilldeck install anthropics/skills --skill pdf --agent codex
skilldeck list --favorite --json
skilldeck update --all --check      # 只检查，不更新
```

在 **设置 › 命令行** 中查看状态并配置 `PATH`，完整用法见 `skilldeck help`。命令行需要桌面 App 运行，没有打开时会尝试自动启动。

## 你的 Skills 留在本机

- **本地工作区。** Skill 内容、版本历史、标签和笔记都保存在你的电脑上，不需要注册账号。目前不提供云同步和团队工作区。
- **改动可恢复。** 安装、发布、更新和删除都有事务记录，中途出错可以恢复。
- **从不执行 Skill。** SkillDeck 只管理文件，不会运行里面的脚本。

> [!IMPORTANT]
> SkillDeck 不执行 Skill，不代表导入的内容可信。交给 Agent 使用前，请先看看来源和内容。删除 Skill 无法撤销，版本历史也不能代替备份。

## 下载

- **macOS** · Apple 芯片：[下载 .dmg](https://skilldeck.cc/download/macos)
- **macOS** · Intel：[下载 .dmg](https://skilldeck.cc/download/macos-intel)
- **Windows** · x64：[下载安装程序](https://skilldeck.cc/download/windows)

需要 macOS 12 或更高版本。历史版本和校验值见 [Releases](https://github.com/Feiyu-Liu/SkillDeck/releases)。

## 参与开发

SkillDeck 使用 Flutter 和 Dart 编写。安装 Flutter 3.50.0 后：

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos      # Windows 上用 -d windows
```

环境准备、测试、CI 和项目结构见 [开发文档](DEVELOPMENT.zh-CN.md)，提交改动前请先看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可证

代码以 [GPL-3.0-or-later](LICENSE) 发布。SkillDeck 的名称和标志不在授权范围内，见 [TRADEMARK.md](TRADEMARK.md)。第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
