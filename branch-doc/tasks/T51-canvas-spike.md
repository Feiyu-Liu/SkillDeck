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

### Decision Log

### Surprises

### Follow-ups

### Outcome
