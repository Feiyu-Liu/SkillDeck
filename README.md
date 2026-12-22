<div align="center">

<a href="https://skilldeck.cc"><img src=".github/assets/readme/hero-en.webp" width="100%" alt="SkillDeck: your Agent Skills, all in one place" /></a>

<br />

[![Release](https://img.shields.io/github/v/release/Feiyu-Liu/SkillDeck?style=flat-square&label=release&labelColor=1e1e1e&color=ee5a24)](https://github.com/Feiyu-Liu/SkillDeck/releases/latest)
[![Platforms](https://img.shields.io/badge/macOS_%7C_Windows-1e1e1e?style=flat-square)](#download)
[![License](https://img.shields.io/badge/GPL--3.0-1e1e1e?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

**[Website](https://skilldeck.cc)** · **[Download](#download)** · **[Command line](#let-your-agent-do-it)** · **[Changelog](https://skilldeck.cc/changelog)** · **[Development](DEVELOPMENT.md)**

</div>

SkillDeck is a free, open-source desktop manager for Agent Skills. Every agent reads its own Skill folder, so the same Skill ends up copied everywhere and some copies go stale. SkillDeck keeps them in one workspace: install once, enable for the agents you choose, and follow updates from the source.

## How it works

<p><img src=".github/assets/readme/steps-en.webp" width="100%" alt="Three steps: paste a source, pick the agents, stay up to date" /></p>

1. **Paste a source.** A GitHub repository, a local folder, or the `npx skills add` line from a README. See every Skill inside, then choose what to install. Pasted commands are only parsed for their source, never run.
2. **Pick the agents.** Enable a Skill everywhere or in a single project. SkillDeck puts the files where each agent expects them.
3. **Stay up to date.** When a source changes, update one Skill or all of them from the Updates page. Your local edits are kept.

## Works with your agents

<p><img src=".github/assets/readme/agents.webp" width="720" alt="Claude Code, Codex, Cursor, Gemini CLI, GitHub Copilot, Windsurf, OpenCode, Kiro, Cline, Trae, Goose, Qwen Code and more" /></p>

81 agents are built in, including Claude Code, Codex, Cursor, Gemini CLI and GitHub Copilot. Using something else? Add a custom path.

## More than an installer

<table>
<tr>
<td width="50%" valign="top">

**Bring your existing Skills**

Find the Skills already in your agent folders and manage them together. Where copies differ, you pick the one to keep. Nothing is overwritten silently.

</td>
<td width="50%" valign="top">

**Read Skills in your language**

Translate a `SKILL.md` and read it next to the original. Translations are cached separately, so what your agent reads never changes. You choose the translation service.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Edit without fear**

Work in a draft and publish when it is ready. Upstream updates merge with your edits, and a conflict leaves the current version in place until you resolve it. Every version is kept.

</td>
<td width="50%" valign="top">

**Keep things findable**

Search, favorites, notes and personal tags. Turning a Skill off does not delete it, so you can turn it back on later.

</td>
</tr>
</table>

## Let your agent do it

<p><img src=".github/assets/readme/cli-en.webp" width="100%" alt="An agent asks to delete two Skills from the command line and SkillDeck waits for your approval" /></p>

The `skilldeck` command shares one workspace with the desktop App. Claude Code, Codex and other agents can use it to find, install, enable and update Skills. Deleting a Skill or replacing its source always needs your approval in the App, and no flag skips it.

```sh
skilldeck install anthropics/skills --skill pdf --agent codex
skilldeck list --favorite --json
skilldeck update --all --check      # only checks, changes nothing
```

Set it up in **Settings › Command Line**, then run `skilldeck help` for everything it can do. The command talks to the desktop App and tries to launch it if it is not running.

## Your Skills stay on your machine

- **Local workspace.** Skill content, version history, tags and notes live on your computer. No account needed. Cloud sync and team workspaces are not available yet.
- **Recoverable changes.** Installs, publishes, updates and deletions are recorded as transactions, so an interrupted change can be recovered.
- **Skills are never run.** SkillDeck manages the files and never executes the scripts inside them.

> [!IMPORTANT]
> Not running a Skill does not make it trustworthy. Review its source and content before an agent uses it. Deleting a Skill cannot be undone, and version history is not a backup.

## Download

- **macOS** · Apple silicon: [Download .dmg](https://skilldeck.cc/download/macos)
- **macOS** · Intel: [Download .dmg](https://skilldeck.cc/download/macos-intel)
- **Windows** · x64: [Download installer](https://skilldeck.cc/download/windows)

Requires macOS 12 or later. Earlier versions and checksums are on the [Releases](https://github.com/Feiyu-Liu/SkillDeck/releases) page.

## Development

SkillDeck is written in Flutter and Dart. With Flutter 3.50.0 installed:

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos      # or -d windows
```

See the [development guide](DEVELOPMENT.md) for prerequisites, tests, CI and project structure, and [CONTRIBUTING.md](CONTRIBUTING.md) before you send a change.

## License

The code is released under [GPL-3.0-or-later](LICENSE). The SkillDeck name and logo are not covered by that license; see [TRADEMARK.md](TRADEMARK.md). Third-party notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
