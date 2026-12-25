<div align="center">

<img src=".github/assets/readme/logo.webp" width="116" alt="SkillDeck logo: a deck of three cards, the front one marked with an S">

# SkillDeck

**The Agent Skills manager for desktop**

Install a skill once, then use it in every agent.

<a href="https://skilldeck.cc/download/macos"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/download-macos-en-dark.webp"><img src=".github/assets/readme/download-macos-en-light.webp" height="60" alt="Download for macOS"></picture></a><a href="https://skilldeck.cc/download/windows"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/download-windows-en-dark.webp"><img src=".github/assets/readme/download-windows-en-light.webp" height="60" alt="Download for Windows"></picture></a>

Free and open source · [Intel Mac](https://skilldeck.cc/download/macos-intel) · [Website](https://skilldeck.cc) · [Command line](#command-line) · [简体中文](README.zh-CN.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/hero-en-dark.webp">
  <img src=".github/assets/readme/hero-en-light.webp" alt="The SkillDeck library: installed skills as cards, with personal tags, favorites, available updates, and how many agents use each one">
</picture>

</div>

Claude Code, Codex, Cursor, Gemini CLI, and GitHub Copilot each keep skills in their own folder. SkillDeck gives you one library for all of them. Collect skills from anywhere, read them properly, and switch each one on for the agents that need it.

## Paste a source, pick what you need

Drop in a GitHub repository, a local folder, or the `npx skills add` command from a README. SkillDeck shows every skill inside, and you choose which ones to install. Pasted commands are only parsed for their source and options, never run.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/install-en-dark.webp">
  <img src=".github/assets/readme/install-en-light.webp" alt="The Add a skill dialog listing the skills found in a GitHub repository, with checkboxes to choose which to install">
</picture>

## One skill, every agent

Flip a switch to give an agent a skill, or take it away. Turn it on everywhere or for a single project, and SkillDeck puts the files where that agent looks for them. Common agents work out of the box, and custom paths connect the rest.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/agents-en-dark.webp">
  <img src=".github/assets/readme/agents-en-light.webp" alt="A skill’s settings page with its Git source and a switch for each agent: Claude Code, Codex, OpenCode, GitHub Copilot, Cursor, and Gemini CLI">
</picture>

## Read it before your agent does

Skills are instructions your agent will follow, so SkillDeck makes them pleasant to read. Translate a `SKILL.md` into your language with the service you configure. The original file stays exactly as it was.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/readme/detail-en-dark.webp">
  <img src=".github/assets/readme/detail-en-light.webp" alt="A skill’s SKILL.md rendered as a formatted document, with its description, headings, and code block">
</picture>

## And the rest of the deck

- **Bring what you already have.** Find skills already sitting in your agent folders and manage them together. When copies differ, you decide which one to keep.
- **Update without losing your edits.** See which skills changed upstream, then update one or all of them. Drafts, merges, conflict handling, and revision history protect your changes.
- **Keep it tidy.** Search, favorites, notes, and colored tags. Light and dark, in English and Chinese.
- **Let your agent help.** The `skilldeck` command works on the same library. Deleting a skill or replacing its source still needs your approval in the App.

## Get started

1. **Download** SkillDeck for [macOS](https://skilldeck.cc/download/macos), [Intel Mac](https://skilldeck.cc/download/macos-intel), or [Windows](https://skilldeck.cc/download/windows).
2. **Collect** skills from a source, or bring in the ones already in your agent folders.
3. **Activate** each skill for the agents that need it, everywhere or for one project.
4. **Maintain** your library from the Updates page when sources change.

> [!TIP]
> **Deactivating is not deleting.** The skill leaves the agent's folder but stays in your library, ready to switch back on. Agents that share a skill folder share its activation state.

## Local-first, with explicit changes

- **Your workspace stays local**: skill content, revision history, favorites, tags, and notes are managed locally. Cloud sync and team workspaces are not currently available.
- **Drafts do not take effect immediately**: unpublished edits do not change the version agents use. Publishing applies changes locally, not to the upstream repository. All activations of a skill use the same published version.
- **Updates stay under your control**: checking for updates does not apply them. If a merge conflict occurs, the current effective version remains in place until you resolve it.
- **Operations support recovery**: installation, publishing, updates, and deletion use workspace operations with transaction records and recovery mechanisms, rather than simply overwriting directories.
- **Translation leaves the original intact**: network translation requires an explicit action and configuration, and sends the selected content to your configured service. Credentials use platform-secure storage; translation caches are separate from skill content.

> [!IMPORTANT]
> SkillDeck's workspace engine does not execute skill content, but that does not make imported instructions or scripts trustworthy. Review their source and content before letting an agent use them. Deleting skills and replacing sources are destructive operations; revision history is not an independent backup.

## Command line

Open **Settings → Command Line** in the App to check the CLI status and follow the instructions to configure your `PATH`. Once available:

```sh
skilldeck help
skilldeck status
skilldeck list --all
skilldeck list --favorite --json
skilldeck update --all --check
```

The last command only checks for updates; it does not apply them. Use `skilldeck help <command>` for the full options.

The CLI is a local client for the desktop App, **not a standalone workspace engine**. Management commands require the App to run. The CLI attempts to launch an installed App unless you pass `--no-launch`. The `help` and `version` commands do not need an App connection.

Requests such as deletion and source replacement require approval in the App; no CLI flag bypasses that approval. Do not start a second process that directly opens the same Workspace while the App is running.

## Run from source

### Prerequisites

Use **Flutter 3.50.0 / Dart 3.14.0** and install the Flutter desktop toolchain for your platform. Run `flutter doctor -v` to check your environment.

| Platform | Build dependencies |
| --- | --- |
| macOS | Xcode and its command-line tools, CocoaPods, and native build tools: `clang`, `cmake`, `ninja`, `pkg-config` |
| Windows | Visual Studio with **Desktop development with C++**, the Windows SDK, and C++ CMake tools. Native builds use Visual Studio's MSVC, CMake, and Ninja, not Unix `clang` / `pkg-config` |

Dependency resolution also requires Git and network access. The workspace compiles the repository's pinned libgit2 through Native Assets, so the first build can take longer. Linux support is limited to the underlying `skills_workspace` package; it is not a desktop App release target.

### Start the desktop App

From the repository root:

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos
```

On Windows, replace the last line with `flutter run -d windows`. Keep the committed dependency lockfiles. No private UI repository or local path override is needed.

Normal development runs **do not require `debug.json`, signing keys, or other private configuration**. App self-updates remain disabled when `SKILLDECK_UPDATE_FEED_URL` is unset. If you configure an update feed, pass only non-secret configuration; never put service credentials in source code or `--dart-define` values.

### Run the CLI from source

Keep the desktop App running, then open another terminal at the repository root:

```sh
cd packages/skilldeck_cli
dart pub get --enforce-lockfile
dart run bin/skilldeck.dart help
dart run bin/skilldeck.dart status --no-launch
```

### Validate changes

For the App, run from `skilldeck-app/`:

```sh
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos --no-pub
flutter test --no-pub
```

For the workspace engine, run from `packages/skills_workspace/`:

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test -j 1
dart test -j 1 integration_test
```

The `-j 1` option prevents native compilation and parallel test workers from competing for memory. The translation package uses `flutter test`, not `dart test`, and separately maintains compatibility with Flutter 3.29.3.

<details>
<summary>Continuous integration and version details</summary>

CI is path-filtered by component. Pull requests run Linux quick checks (formatting, strict analysis, complete unit tests, plus Workspace generation and native integration). Pushes to `main` add macOS arm64 (`macos-15`), Windows x64 (`windows-2022`), and Linux x64 (`ubuntu-24.04`) verification. App desktop E2E runs only on macOS and Windows; Linux App checks are unit/static checks, not a delivery target. Workspace desktop integration also runs headlessly on Linux. macOS Intel verification remains deferred.

The SDK is pinned to Flutter **3.50.0 / Dart 3.14.0**. Translation and its example additionally analyze and test on Flutter **3.29.3**, including an example Linux Debug build. Main verification includes Workspace's 85% coverage and native ABI gates, and translation example Debug builds on all three platforms.

Workspace and App workflows accept manual `quick` or `merge` verification from the Actions tab; CLI and Translation manual runs verify all supported platforms. There are **no tag-triggered release, signing, notarization, deployment, or publication jobs**, and no private UI credentials are required. macOS tests use only a local ad-hoc Debug identity. Stale PR runs are canceled; main runs are not. No build artifacts or private logs are uploaded.

Workflow policy can be checked offline with `ruby .github/tests/workflow_policy_test.rb`; workflow syntax can be checked with `actionlint .github/workflows/*.yml`. Standard runner architecture references: [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

</details>

## Project structure

| Path | Responsibility |
| --- | --- |
| [`skilldeck-app/`](skilldeck-app/) | Flutter desktop App: interface, settings, workspace orchestration, and local command host |
| [`packages/skills_workspace/`](packages/skills_workspace/) | Transactional skill lifecycle, activation, SQLite metadata, and native Git revision engine |
| [`packages/skills_translation/`](packages/skills_translation/) | Independent Markdown translation and content-addressed cache |
| [`packages/skilldeck_cli/`](packages/skilldeck_cli/) | The `skilldeck` CLI and local App communication protocol |
| [`release/`](release/), [`tool/`](tool/) | Build and release helpers; releases still require separately configured signing and distribution environments |

Start with the [Context Map](CONTEXT-MAP.md) for module boundaries. See [Skill Workspace](CONTEXT.md) for workspace terminology and behavior contracts.

## License

SkillDeck is free software under [GPL-3.0-or-later](LICENSE). See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. The skills shown in the screenshots come from the public [anthropics/skills](https://github.com/anthropics/skills), [vercel-labs/agent-skills](https://github.com/vercel-labs/agent-skills), and [obra/superpowers](https://github.com/obra/superpowers) repositories and belong to their authors.
