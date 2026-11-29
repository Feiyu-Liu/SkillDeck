# T51 Canvas spike on macOS, 2026-11-29

The prototype is commit `cf1d351` on the pushed
`spike/canvas-20261129` branch, cut from `3b6bddd` after T50. Work started at
11:52 Singapore time and native checks finished by 14:19, including the wait
for the host UI slot. The separate `lib/main_canvas_spike.dart`
entrypoint uses the SkillDeck macOS Runner with a distinct bundle identifier
and opens only four synthetic local files. It has its own Command Host socket
and never opens a Workspace. Phase 3 would give Canvas its own App feature and
mount it as a `StatefulShellBranch` in `lib/app/app_router.dart`, using
`SkillsManagerShell` for the sidebar and content frame.

## Web view

| Candidate | Licence | Embedding and build evidence |
| --- | --- | --- |
| `webview_flutter` 4.14.1 with `webview_flutter_wkwebview` 3.27.2 | BSD-3-Clause for both | Selected. `WebViewWidget` is embedded in the Runner alongside Flutter controls. CocoaPods and the debug Runner build passed. Locked App resolution adds these two packages, the platform interface and the Android implementation. No existing Dart package versions changed. |
| `flutter_inappwebview` 6.1.5 | Apache-2.0 | The package declares macOS support and documents an inline Flutter view. Source and licence checked. No App lockfile or build trial. |
| `desktop_webview_window` 0.4.3 | Apache-2.0 | The documented `WebviewWindow.create()` opens a separate native browser window. Source and licence checked. No App lockfile or build trial. |

Package sources and release licences. [webview_flutter](https://pub.dev/packages/webview_flutter/versions/4.14.1) · [WKWebView implementation](https://pub.dev/packages/webview_flutter_wkwebview/versions/3.27.2) · [flutter_inappwebview](https://pub.dev/packages/flutter_inappwebview/versions/6.1.5) · [desktop_webview_window](https://pub.dev/packages/desktop_webview_window/versions/0.4.3)

## Marks, media and editing

- On the native macOS window, dragging around the gray Ready badge and saving
  a note immediately drew an orange rectangle and label. The blue Flutter
  rectangle also composited over WKWebView and coincided with the marked
  region at 100%. At 150%, the blue rectangle stayed at its original viewport
  position. After scrolling, the orange mark moved with the badge and the blue
  rectangle remained fixed. The document layer handled both motions using
  document-local CSS coordinates. [100% overlay](../screenshots/T51/02-flutter-overlay-100.png) · [150% after scrolling](../screenshots/T51/03-overlay-150-scrolled.png)
- The `.marks.json` sidecar beside each result stores `region`, `note` and a
  SHA-256 `contentHash` from the revision that was marked. The live App
  redrew the same mark when the HTML file refresh produced a new hash.
- In the same embedded view, the SVG and PNG both rendered. The native video
  control played an 8-second H.264 MP4. WKWebView reported 6 seconds during
  capture and 8 of 8 seconds at the end. [SVG](../screenshots/T51/06-svg.png) · [PNG](../screenshots/T51/07-png.png) · [MP4 in playback](../screenshots/T51/08-mp4-playing.png)
- Edit heading selected the fixture heading in the embedded page. Typing
  `Weekend trail field guide` and pressing Return saved it into the source
  file. The atomic write escapes text and rejects a changed source hash or
  missing heading. The second replay kept the heading and changed the
  West trail sentence, both visible in the resulting accessibility tree.
  [Heading retained](../screenshots/T51/05-heading-retained.png)

## Round trip

The bundled `skilldeck mcp` advertises only `read_canvas_marks` when
`CANVAS_SPIKE_DIR` is set. It uses T50's stdio server and authenticated Command
Host protocol. The running spike App returns the active relative result path,
its current hash and its stored marks. The CLI receives no file path argument
and it does not read the sidecar. A direct stdio probe verified discovery and a
sanitized error with the scratch App offline. A headless authenticated Command
Host test verified the App result, preservation of the original mark hash after
an external HTML edit, and isolation between HTML and SVG marks.

The same stdio probe read the note drawn in the native window from the running
App. Text and structured content agreed. The mark covered approximately
`x=57, y=280, width=91, height=47` CSS pixels and recorded the initial content
hash `76dab6f4`. A deterministic replay read the note through MCP, updated only
the badge background to green, and replaced the fixture atomically. The
Canvas picked up the update automatically. The current hash changed to
`1e81d2e3`. The orange region, note and original hash stayed intact.
[Before replay](../screenshots/T51/01-html-mark-before-replay.png) · [After replay](../screenshots/T51/04-html-mark-after-replay.png)

After the inline heading change, the second deterministic replay checked the
App-reported file hash, read the HTML with the new heading, and changed only
the West trail sentence. The Canvas refreshed again and both the heading and
the original mark remained. The file hash advanced from `24578edc` to `ee80aba1`.

Claude Code was blocked at the configured model endpoint. The isolated
readiness probe with a one-run `--model sonnet` override exited 1 with
`ECONNREFUSED`. The two fixture updates above were deterministic replays. The
global Claude and Codex config fingerprints matched before and after the probe.

Eight native window screenshots were captured and individually checked for
private information before saving. No short recording was captured.

## Recommendation and risks

Use the embedded `WebViewWidget`, an App-owned result reader, and marks drawn
inside the document. Allocate approximately 5 to 8 engineering days for a
first macOS-only production slice with a Canvas route, one result per Canvas,
passive local HTML/SVG/PNG/MP4, persisted rectangle notes, a read-only MCP
tool and automated plus native acceptance checks. Re-estimate rich editing,
platform expansion and review workflows separately.

- Region coordinates track the document during scroll and controlled zoom.
  An Agent that restructures the page can move the underlying target. Carry
  the mark's original hash through to the UI and decide how stale marks should
  be reviewed before investing in DOM anchors or rebasing.
- The renderer uses a restrictive content policy and local directory access
  for this controlled fixture. Arbitrary result HTML needs a production
  isolation design for file scope, navigation, script execution, bridge
  validation and remote assets. Live JavaScript results, standalone HTML with
  its own head, and untrusted file trees were outside the test.
- The watcher hashes the small active file twice a second. Large media,
  platform event coalescing and atomic-replace patterns need separate testing.
  The heading edit verifies its original hash before writing, but the spike
  does not lock out concurrent external writers between hash check and rename.
- Mac key focus, compositing, codecs and playback vary with OS and hardware.
  The build used arm64 on macOS 27.0.1, Xcode 27.2, Flutter 3.50.0 and Dart
  3.14.0. Additional OS versions and Windows are outside this evidence.

## Reproduction

In the spike checkout, from `skilldeck-app` on macOS:

```sh
canvas_dir=$(mktemp -d /tmp/skilldeck-canvas.XXXXXX)
mkdir "$canvas_dir/files"
cp test/fixtures/canvas_spike/result.* "$canvas_dir/files/"
PUB_HOSTED_URL=https://pub.dev flutter pub get --enforce-lockfile
PUB_HOSTED_URL=https://pub.dev flutter build macos --debug --no-pub \
  --target lib/main_canvas_spike.dart --dart-define="CANVAS_SPIKE_DIR=$canvas_dir"
open -n 'build/macos/Build/Products/Debug/SkillDeck Canvas Spike.app'
```

Place this project `.mcp.json` in the scratch `files` folder. Replace the command with
its absolute path inside the freshly built App and the environment value with
the same `$canvas_dir` used at build time.

```json
{
  "mcpServers": {
    "skilldeck": {
      "type": "stdio",
      "command": "/absolute/path/SkillDeck Canvas Spike.app/Contents/Helpers/skilldeck",
      "args": ["mcp"],
      "env": {"CANVAS_SPIKE_DIR": "/tmp/skilldeck-canvas.XXXXXX"}
    }
  }
}
```

Select HTML, choose Mark region, drag around the gray Ready badge, then save
`Set the Ready badge background to green.` as the note. Start Claude Code
from the scratch folder containing `.mcp.json` and ask it to call
`read_canvas_marks` and apply the note to the HTML. Compare the badge before
and after, then use Edit heading and Return to save a small change. Ask Claude
to read the new HTML and preserve the heading while editing the second
section. Switch to SVG, PNG and MP4 and play the MP4 with its native controls.

## Automated checks

- App and CLI locked resolution passed with the pub.dev registry.
- App whole-package `flutter analyze --fatal-infos --no-pub` passed.
- App `flutter test --no-pub -j 1` passed 1,344 tests with two existing skips.
  The two focused spike tests also passed on their own.
- CLI `dart analyze --fatal-infos` and `dart test` passed all 120 tests.
- The scope-specific Dart formatting and `git diff --check` passed.
- `flutter build macos --debug --no-pub --target lib/main_canvas_spike.dart`
  with the scratch define produced `SkillDeck Canvas Spike.app` and its
  bundled SkillDeck MCP helper.
