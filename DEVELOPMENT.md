# Developing SkillDeck

**English** · [简体中文](DEVELOPMENT.zh-CN.md)

## Prerequisites

Use **Flutter 3.50.0 / Dart 3.14.0** and install the Flutter desktop toolchain for your platform. Run `flutter doctor -v` to check your environment.

| Platform | Build dependencies |
| --- | --- |
| macOS | Xcode and its command-line tools, CocoaPods, and native build tools: `clang`, `cmake`, `ninja`, `pkg-config` |
| Windows | Visual Studio with **Desktop development with C++**, the Windows SDK, and C++ CMake tools. Native builds use Visual Studio's MSVC, CMake, and Ninja, not Unix `clang` / `pkg-config` |

Dependency resolution also requires Git and network access. The workspace compiles the repository's pinned libgit2 through Native Assets, so the first build can take longer. Linux support is limited to the underlying `skills_workspace` package; it is not a desktop App release target.

## Start the desktop App

From the repository root:

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos
```

On Windows, replace the last line with `flutter run -d windows`. Keep the committed dependency lockfiles. No private UI repository or local path override is needed.

Normal development runs **do not require `debug.json`, signing keys, or other private configuration**. App self-updates remain disabled when `SKILLDECK_UPDATE_FEED_URL` is unset. If you configure an update feed, pass only non-secret configuration; never put service credentials in source code or `--dart-define` values.

## Run the CLI from source

Keep the desktop App running, then open another terminal at the repository root:

```sh
cd packages/skilldeck_cli
dart pub get --enforce-lockfile
dart run bin/skilldeck.dart help
dart run bin/skilldeck.dart status --no-launch
```

The CLI is a local client for the desktop App, **not a standalone workspace engine**. Management commands need the App running; pass `--no-launch` to stop the CLI from starting it. `help` and `version` work without the App. Never start a second process that opens the same Workspace directly while the App is running.

## Validate changes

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

## CI

CI is path-filtered by component. Pull requests run Linux quick checks (formatting, strict analysis, complete unit tests, plus Workspace generation and native integration). Pushes to `main` add macOS arm64 (`macos-15`), Windows x64 (`windows-2022`), and Linux x64 (`ubuntu-24.04`) verification. App desktop E2E runs only on macOS and Windows; Linux App checks are unit/static checks, not a delivery target. Workspace desktop integration also runs headlessly on Linux. macOS Intel verification remains deferred.

The SDK is pinned to Flutter **3.50.0 / Dart 3.14.0**. Translation and its example additionally analyze and test on Flutter **3.29.3**, including an example Linux Debug build. Main verification includes Workspace's 85% coverage and native ABI gates, and translation example Debug builds on all three platforms.

Workspace and App workflows accept manual `quick` or `merge` verification from the Actions tab; CLI and Translation manual runs verify all supported platforms. There are **no tag-triggered release, signing, notarization, deployment, or publication jobs**, and no private UI credentials are required. macOS tests use only a local ad-hoc Debug identity. Stale PR runs are canceled; main runs are not. No build artifacts or private logs are uploaded.

Workflow policy can be checked offline with `ruby .github/tests/workflow_policy_test.rb`; workflow syntax can be checked with `actionlint .github/workflows/*.yml`. Standard runner architecture references: [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

## Project structure

| Path | Responsibility |
| --- | --- |
| [`skilldeck-app/`](skilldeck-app/) | Flutter desktop App: interface, settings, workspace orchestration, and local command host |
| [`packages/skills_workspace/`](packages/skills_workspace/) | Transactional skill lifecycle, activation, SQLite metadata, and native Git revision engine |
| [`packages/skills_translation/`](packages/skills_translation/) | Independent Markdown translation and content-addressed cache |
| [`packages/skilldeck_cli/`](packages/skilldeck_cli/) | The `skilldeck` CLI and local App communication protocol |
| [`release/`](release/), [`tool/`](tool/) | Build and release helpers; releases still require separately configured signing and distribution environments |

Start with the [Context Map](CONTEXT-MAP.md) for module boundaries. See [Skill Workspace](CONTEXT.md) for workspace terminology and behavior contracts.
