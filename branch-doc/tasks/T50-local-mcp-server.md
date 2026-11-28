# ExecPlan: T50 SkillDeck's local MCP server, reached through the CLI

Phase 2, P2-M2. CLI and App. Simplicity rules: see `../execplan-template.md`.

## Set by the planner

### Goal

An Agent such as Claude Code or Codex can start `skilldeck mcp` as a local MCP
server over stdio and call one read-only tool, `list_skills`. The answer comes
from the running App, through the existing Command Host. This is the base for
the later Resource, Tool Gateway, and Canvas tools.

### Context

- **Read first:**
  - `CLAUDE.md`, "skilldeck CLI and the Command Host";
  - `packages/skilldeck_cli/lib/src/cli/command_catalog.dart` and the
    `list` command end to end;
  - `skilldeck-app/lib/features/command_host/`.
- **The App stays the authority.** The CLI never opens the Workspace. The MCP
  server is a thin adapter: MCP on stdio on one side, the Command Host
  protocol on the other.
- **Hosts:** only Claude Code and Codex matter now (maintainer, 2026-11-29).

### Contract

- **New CLI command:** `skilldeck mcp`.
  - It speaks MCP over stdio. stdout carries only MCP JSON-RPC; diagnostics go
    to stderr.
  - Server name `skilldeck`. It reports the CLI version.
  - It does **not** launch the App at startup. On the first tool call it
    finds or launches the App, as the CLI already does.
- **One tool, `list_skills`:**
  - no input;
  - returns each installed Skill's name, description, and the Agents it is
    active in, as text content plus structured content;
  - marked read-only.
- **Errors as tool results** (`isError: true`), never as crashes. Their text:
  - the App could not be opened: "SkillDeck couldn't be opened. Open SkillDeck
    and try again."
  - any other Command Host failure: "SkillDeck couldn't answer. Try again."

  No paths, stack traces, or server text appear in results.
- **Dependency:** you may add one MCP server library, preferably the Dart
  team's `dart_mcp`, if its licence is BSD or MIT and it supports a stdio
  server. Otherwise, implement only the messages this card needs:
  - `initialize`;
  - `tools/list`;
  - `tools/call`;
  - `ping`.

  Record the choice in the Decision Log.
- **No Command Host protocol change** unless `list` cannot return the
  description and Agents. If it cannot, add only those fields, and keep old
  clients working.

### Acceptance

- **CLI tests with a fake App host:**
  - initialize, then `tools/list`, then `tools/call` for `list_skills`;
  - both error results;
  - nothing but JSON-RPC on stdout;
  - the App is not launched before the first tool call.
- **Manual check on the Mac,** recorded in
  `../validation/t50-local-mcp-<date>.md`:
  - **Claude Code:** in a scratch folder, add a project `.mcp.json` that
    starts `skilldeck mcp`, then ask Claude Code to list SkillDeck Skills.
  - **Codex:** start it with a one-run `-c mcp_servers.skilldeck...`
    override, then ask the same.
  - **Do not edit the global `~/.claude.json` or `~/.codex/config.toml`.**
  - Record the exact config used, so a later card can automate it.
- **Gates:** the CLI and App gates from `CLAUDE.md`, each with its own exit
  code.

### Scope fence

- **In scope:**
  - the CLI command;
  - the MCP adapter;
  - the minimal Command Host change, if needed;
  - tests;
  - the validation note.
- **Out of scope:**
  - App UI;
  - registering the server in Agent configs automatically (a later
    first-run card);
  - any tool other than `list_skills`;
  - Windows.
- **Expected size:** about 5–8 files, 400–800 lines with tests.

### Stop and ask if

- A stdio MCP server cannot be built in this pure-Dart package without a
  native dependency.

## Maintained by Codex

### Progress

- 2026-11-29: implemented the stdio adapter using the existing App launcher
  and list command. Validation pending.

### Decision Log

- Use Dart team's `dart_mcp` 0.5.2 (BSD-3-Clause, pure Dart, stdio supported).
  Existing `list` already returns description and activation Agent IDs; no
  Command Host protocol change or Workspace access is needed. Strip unrelated
  fields before returning MCP content.
- Preserve existing dependency versions by resolving against the lockfile's
  pub.dev registry; the local mirror initially caused unrelated upgrades.

### Surprises

### Follow-ups

### Outcome

Implementation and automated gates complete: CLI 120 tests, strict analysis,
format and locked pub resolution pass; isolated App 1339 tests / 2 existing
skips and whole-package analysis pass. Combined post-T45 App tests (1342 / 2
skips) and macOS E2E (6) also pass. Codex called the real tool successfully
(195 Skills). Claude Code's configured model service returned ECONNREFUSED in
both default and one-run sonnet attempts, so its manual round trip remains
blocked and is not counted as passed. Global config fingerprints unchanged.
See `../validation/t50-local-mcp-2026-11-29.md`.
