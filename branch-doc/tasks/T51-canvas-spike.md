# ExecPlan: T51 Spike: a Canvas inside the SkillDeck App on macOS

Phase 2, P2-M3. **A spike: its code is not merged.** Simplicity rules: see
`../execplan-template.md`. The spike's code may cut corners; its report may
not.

## Set by the planner

### Goal

Answer, with working evidence, whether the SkillDeck App can host a Canvas on
which:
- a person sees an Agent's result (HTML, SVG, image, video);
- the person marks a region and writes a note;
- an Agent reads those marks over MCP, changes the file, and the Canvas shows
  the new version.

### Context

- **Decision:** the Canvas is built into the SkillDeck App. Phase 3 builds it;
  this spike de-risks it.
- **Read first:**
  - T50 as delivered (the local MCP server);
  - the App's shell and navigation, to see where a Canvas view would live.
- **Work on a new branch, `spike/canvas-20261129`,** cut from
  `claude/amazing-keller-unt4dd` after T50. Push the branch, but never merge
  it. Only the report goes to `claude/amazing-keller-unt4dd`.

### Questions to answer

1. **Web view:**
   - Which package shows local HTML and SVG inside a Flutter macOS window?
     Candidates: `webview_flutter` with macOS support,
     `flutter_inappwebview`, and `desktop_webview_window`.
   - Can it be embedded in the App's own view, or only as a separate window?
   - How does each fit the App's lockfile and build? Record each tried
     package, its licence, and its result.
2. **Marks:**
   - Can the App draw a rectangle over the web view? If not, draw it inside
     the page with injected script.
   - Which approach is reliable at different zoom levels and while
     scrolling?
3. **Images and video:** show a PNG and play an MP4 from the same view.
4. **The round trip:**
   - Store marks as a small JSON file next to the result file: region, note,
     and the result file's content hash.
   - Add one spike-only MCP tool, `read_canvas_marks`, to T50's server.
   - In Claude Code, ask "look at my notes on the canvas and fix them". The
     Agent reads the marks and edits the HTML.
   - The Canvas notices the file change and reloads, keeping the marks.
5. **The person's own edit:** can the person change one text in the HTML
   view? Then a second Agent request reads the changed file and keeps that
   edit. If this cannot be done simply, say so.

### Acceptance

- **Report:** `../validation/canvas-spike-<date>.md`, with:
  - an answer to each question;
  - what worked and what did not;
  - the recommended approach, with its rough size for Phase 3;
  - the risks.
- **Screenshots:** `../screenshots/T51/`. Show the HTML with marks, the SVG,
  the image, the video frame, and before and after the Agent's edit.
- **A short screen recording** of the round trip, if the Mac can make one.
  Attach it to the report, or link it from the spike branch.
- **Time box:** about four hours of work. When the time is up, stop and
  report what is known.

### Scope fence

- **In scope:** the spike branch and the report.
- **Out of scope:**
  - production code on the main working branch;
  - UI polish;
  - Windows;
  - Agent hosts other than Claude Code.

### Stop and ask if

Nothing. This is a spike: record blockers in the report and stop.

## Maintained by Codex

### Progress

- 2026-11-29, 11:52 Singapore time. Cut the spike branch from `3b6bddd`.
- macOS debug build and App analysis passed. All 1,344 App tests and 120 CLI tests passed, with two existing App skips.
- Verified the isolated macOS window with all four formats, document marks at 100% and 150%, and a keyboard heading edit.
- Read the live mark through MCP and verified two deterministic edit and reload replays. Captured eight screenshots.

### Decision Log

- Use `webview_flutter` 4.14.1 with its macOS WKWebView implementation. It resolves against the App lockfile and builds in the Runner.
- Put document marks inside the WKWebView and include a viewport-fixed Flutter rectangle for direct comparison.
- Use a separate Runner entrypoint and scratch Command Host. This preserves App authority for marks without connecting the spike to a Workspace.
- Restrict inline editing to one synthetic HTML heading with a hash check and atomic write.

### Surprises

- Flutter can paint a rectangle above WKWebView on this Mac. The fixed viewport rectangle drifted at 150% and while scrolling.
- The Claude Code model readiness probe exited with `ECONNREFUSED`.

### Follow-ups

- Choose how Phase 3 presents marks after a layout-changing result edit and define the trust boundary for arbitrary local HTML.

### Outcome

The prototype is pushed as `cf1d351` on `spike/canvas-20261129`.
Recommend the embedded WKWebView with a document overlay for Phase 3. Native
rendering, playback, annotating, MCP readback, deterministic reload and the
inline heading edit passed. The Claude Code round trip remains blocked by the
configured model endpoint. Screenshots accompany the report. No recording
was captured. [Validation report](../validation/canvas-spike-2026-11-29.md)
