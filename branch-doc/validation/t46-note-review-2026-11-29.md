# T46 note review fixes — 2026-11-29

Distinct titles cover known/unknown devices and equal device names. Resolved
versions stay visible without active Use this buttons. New-device checkbox
spacing uses `AppSpacing.sm` (8 px).

## Validation

An isolated checkout of the task branch plus only T46 changes avoids counting
T45's unresolved status-mapping regression as a T46 result.

| Command | Exit | Result |
| --- | --- | --- |
| `flutter pub get --enforce-lockfile` | 0 | Existing maintainer local overrides and pre-T50 lock snapshot |
| `dart format --output=none --set-exit-if-changed .` | 0 | 385 files unchanged |
| `flutter analyze --fatal-infos --no-pub` | 0 | Whole isolated App; no unrelated probe files |
| `flutter test --no-pub` | 0 | 1339 passed, 2 existing skips |
| `flutter test --no-pub -d macos integration_test/skills_manager_desktop_e2e_test.dart` | 0 | 6 passed |
| Native capture: note-review | 0 | T39 capture code, including scrolled titles |
| Native capture: new-device | 0 | T39 capture code |

Initial strict-lock attempt using the committed lock with this machine's local
path overrides exited 65; the existing local lock snapshot was required. It is
not part of this commit. A pristine CI dependency gate remains distinct.

## Screenshots

16 images under `../screenshots/T46/`: known/unknown device titles, resolved
elsewhere, and new-device rows, each EN/ZH × light/dark. Every committed image
was visually inspected individually: no emails, human names, codes, tokens or
autofill menus. Studio/Laptop are synthetic device labels. The note captures are
scrolled to expose both version titles without changing the dialog layout.

No note synchronization, history or Workspace behavior changed. Evidence is
macOS arm64 development acceptance, not a Windows or release qualification.


## Clean checkout verification

A detached checkout of `011d5dd` used the committed App and CLI lockfiles with Flutter 3.50.0 and Dart 3.14.0. The sequential T45 and T46 runs shared a fresh isolated package cache and resolved dependencies from pub.dev and the committed Git references. Neither checkout had a local override file.

| Check | Exit | Result |
| --- | --- | --- |
| App `flutter pub get --enforce-lockfile` | 0 | Committed dependencies resolved |
| `dart format --output=none --set-exit-if-changed .` | 0 | 385 files unchanged |
| `flutter analyze --fatal-infos --no-pub` | 0 | Passed |
| `flutter test --no-pub --reporter expanded` | 0 | 1,339 passed, 2 skipped |
| Bundled CLI `dart pub get --enforce-lockfile` | 0 | Committed dependencies resolved |
| `flutter test --no-pub -d macos integration_test/skills_manager_desktop_e2e_test.dart --reporter expanded` | 0 | 6 passed |
| App, CLI and CocoaPods lockfile checks | 0 | Worktree clean |
