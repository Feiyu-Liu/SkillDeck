# SkillDeck 开发文档

[English](DEVELOPMENT.md) · **简体中文**

## 准备环境

使用 **Flutter 3.50.0 / Dart 3.14.0**，并安装对应平台的 Flutter 桌面开发工具链。先运行 `flutter doctor -v` 检查环境。

| 平台 | 构建依赖 |
| --- | --- |
| macOS | Xcode 及命令行工具、CocoaPods；原生构建工具 `clang`、`cmake`、`ninja`、`pkg-config` |
| Windows | Visual Studio 的 **Desktop development with C++** 工作负载、Windows SDK 和 C++ CMake tools；原生构建使用 Visual Studio 提供的 MSVC、CMake 与 Ninja，不要求 Unix 的 `clang` / `pkg-config` |

依赖解析还需要 Git 和网络连接。工作区会通过 Native Assets 编译仓库内固定版本的 libgit2，首次构建可能较慢。Linux 支持限于底层 `skills_workspace` 包，不是桌面 App 的发布目标。

## 启动桌面 App

在仓库根目录执行：

```sh
cd skilldeck-app
flutter pub get --enforce-lockfile
flutter run -d macos
```

Windows 将最后一行替换为 `flutter run -d windows`。保留已提交的依赖锁文件，不需要私有 UI 仓库或本机路径覆盖。

普通开发运行**不需要 `debug.json`、签名密钥或其他私有配置**。未设置 `SKILLDECK_UPDATE_FEED_URL` 时，App 自更新保持关闭。若自行配置更新源，只传入非秘密配置；不要把服务凭据写入源码或 `--dart-define`。

## 使用源码版 CLI

先保持桌面 App 运行，再从仓库根目录打开另一个终端：

```sh
cd packages/skilldeck_cli
dart pub get --enforce-lockfile
dart run bin/skilldeck.dart help
dart run bin/skilldeck.dart status --no-launch
```

CLI 是桌面 App 的本地客户端，**不是独立的工作区引擎**。管理命令需要 App 运行，可用 `--no-launch` 禁止自动启动；`help` 和 `version` 不需要 App。不要在 App 运行时另起进程直接打开同一个 Workspace。

## 检查修改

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

## CI

CI 按组件路径触发。PR 在 Linux 上执行快速检查（格式、严格分析、完整单元测试，以及 Workspace 代码生成和原生集成测试）。推送到 `main` 后增加 macOS arm64（`macos-15`）、Windows x64（`windows-2022`）及 Linux x64（`ubuntu-24.04`）验证。App 桌面 E2E 仅在 macOS 和 Windows 执行；Linux App 检查只覆盖单元测试与静态分析，不是交付目标。Workspace 桌面集成测试也会在 Linux 虚拟显示环境运行。macOS Intel 验证仍延期。

SDK 固定为 Flutter **3.50.0 / Dart 3.14.0**。翻译包及示例还会在 Flutter **3.29.3** 上分析、测试，并构建 Linux Debug 示例。主分支验证包含 Workspace 的 85% 覆盖率门槛、原生 ABI 检查，以及翻译示例的三平台 Debug 构建。

Workspace 和 App 工作流可在 Actions 页面手动选择 `quick` 或 `merge`；CLI 和翻译工作流的手动运行会验证全部支持的平台。**没有标签触发的发行构建、发行签名、公证、部署或发布任务**，也不需要私有 UI 凭证。macOS 测试仅使用本地 ad-hoc Debug 签名。过期 PR 运行会取消，主分支运行不会取消。不上传构建产物或私有日志。

可离线运行 `ruby .github/tests/workflow_policy_test.rb` 检查工作流策略，使用 `actionlint .github/workflows/*.yml` 检查工作流语法。标准 runner 架构见 [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)。

## 项目结构

| 路径 | 职责 |
| --- | --- |
| [`skilldeck-app/`](skilldeck-app/) | Flutter 桌面 App：界面、设置、工作区编排与本地命令服务 |
| [`packages/skills_workspace/`](packages/skills_workspace/) | 事务型 Skill 生命周期、激活、SQLite 元数据及原生 Git 版本引擎 |
| [`packages/skills_translation/`](packages/skills_translation/) | 独立的 Markdown 翻译与内容寻址缓存 |
| [`packages/skilldeck_cli/`](packages/skilldeck_cli/) | `skilldeck` CLI 及 App 本地通信协议 |
| [`release/`](release/)、[`tool/`](tool/) | 构建与发布辅助工具；发布仍需单独配置签名和分发环境 |

理解模块边界可从 [Context Map](CONTEXT-MAP.md) 开始；工作区的术语与行为约束见 [Skill Workspace](CONTEXT.md)。
