# Context Map

This repository spans more than one bounded context. Each context owns its own
ubiquitous language; this map lists them and how they relate. Add a context here
only when it has real, modeled terms of its own.

## Contexts

- [Skill Workspace](./CONTEXT.md) — the local Workspace for durable Repository
  Copies, Activations, Skill Slots, Source Lineages, Draft and published revision
  history, Favorite, Note, Personal Tags, and the transactional lifecycle that
  installs, organizes, edits, publishes, activates, updates, adopts, and removes
  Skills. SQLite owns the relational control plane and Operation Records/Subjects;
  isolated Git Stores own immutable revision bytes and ancestry. The production
  implementation is `packages/skills_workspace/`. It supersedes the former Core
  and Library package split and is the App's sole Skill Workspace authority.
- [Translation](./packages/skills_translation/CONTEXT.md) — first-class,
  cross-platform translation of selected Markdown content in
  `packages/skills_translation/`. One selected `.md` document and Translation
  Scope form one Translation Job; a Provider may segment prose internally, but
  only a successful scoped Job produces a cacheable Completed Translation.
  OpenAI-compatible Chat Completions and
  Anthropic Messages are the cross-platform Provider baseline. Translation owns a
  **content-addressed, disposable** cache keyed on `(slotKey, contentHash,
  documentIdentifier, targetLanguage, scope)`, with provider/model stored as
  provenance rather than cache identity. It retains no parallel Provider/model
  history for the same Source Document, Target Language, and Scope. A content-hash
  change makes stale translations immediately unavailable and deletes them.
  A successful new Job atomically replaces
  the old result; failure or cancellation leaves the old result available as fallback.
  Offline mode may read a matching Completed Translation but never queues a Job or sends
  content when the network returns. Network Jobs require an explicit user action and
  user-configured Endpoint under ADR-0062; the package adapters are implemented, while
  App consent, credentials, settings, and UI composition are owned by the App. The App
  stores non-secret Provider configuration as one versioned SharedPreferences snapshot
  and keeps credential values exclusively in platform secure storage.
  Translation and rendering share source-anchored Markdown block identities so
  live Drafts can replace completed blocks in place without mutating source.
- **Resource Library** — owns private reusable Resources on the device,
  including logos, images, fonts, colors, text and documents. The
  `packages/skills_resources/` package owns the SQLite metadata and
  content-addressed file store. Resources have their own identities and
  lifecycle, independent of Skill Workspace.
- [SkillDeck Cloud](./packages/skills_cloud/CONTEXT.md) — accepted with the
  ADR-0105 revision of 2026-11-23. It owns Cloud Accounts, Devices, Teams, Cloud
  Sessions, Personal Sync, and Distribution. Personal Sync replicates one
  account's Cloud Library between its Devices through state Reconciliation
  against server Lineage Heads. Distribution delivers immutable Releases
  through Channels whose Grants name the audience: one person (Individual
  Sharing), a Team, or the public (Marketplace). Only Personal Sync, Phase 1, is
  buildable, on macOS and Windows; Cloud stays off on a platform until its HTTP
  client passes the Cloud HTTP qualification suite. The package `packages/skills_cloud/` holds only its context until
  implementation starts.

## Relationships

- **Skill Workspace → Translation:** Translation consumes one selected Markdown
  document from a Repository Copy plus the published Slot Key and content hash. It is
  strictly read-only with respect to skill content and never mutates the repository or
  any Activation.
- **App composition:** `skilldeck-app/` (Dart package `skills_manager`, the desktop app) is the single front end and
  composes Skill Workspace, Translation and the Resource Library; the contexts do not depend on each other
  directly.
- **`skilldeck` CLI → App:** the CLI is a client of the running App's local
  **Command Host** and never opens the Workspace (ADR-0111). It is a remote control
  for the one front end, not a second one, and carries no caller identity.
  Destructive requests become **Approval Requests** that the user confirms in the
  App.
- **SkillDeck Cloud → Skill Workspace:** Cloud uses only the reviewed Workspace
  seams: Revision Pack export, Revision Pack import into staging, the Sync
  apply contract, the committed-change feed, and Cloud provenance Source
  Descriptors. Pack export and import are local file operations, and Cloud moves
  packs over HTTPS itself. Remote state changes a device only through a local
  Workspace transaction. The Workspace knows nothing of accounts, Cloud
  Lineages, Channels, Grants, or credentials, and does no cloud network I/O.
  Cloud Lineage to Managed Skill ID mappings live only in Cloud.
- **App composition → SkillDeck Cloud:** the App composes Cloud. Cloud reaches
  the Workspace through the same `SkillsWorkspaceRepository` decorator chain as
  the GUI, and the App keeps Cloud Sessions in platform secure storage. Cloud stays optional. Without an account
  or with the service unreachable, every local operation keeps working.

## Notes

- Translation deliberately lives **outside** Skill Workspace. Translation is network-
  and LLM-facing and is therefore a separate context with a separate disposable cache.
- The upstream TypeScript/npm `skills` CLI is a read-only compatibility reference
  for Skill Workspace source/discovery behavior, not a context in this repository.
- **SkillDeck Cloud** (`packages/skills_cloud/`) is
  accepted and scheduled (PRD §6 M6, ADR-0105, ADR-0107). It replaces the earlier
  planned Skill Marketplace context. The ADR-0105 revision of 2026-11-23 models
  Individual Sharing, Team Distribution, and the Marketplace as one Distribution
  model, and orders the phases Personal Sync, Individual Sharing, Team
  Distribution, Marketplace.

  It lives **outside** Skill Workspace, consuming it through the seams in ADR-0105
  decision 9 as revised. Skill content travels as Revision Packs over the Cloud
  HTTPS API. The embedded `libgit2` writes and indexes packs locally and is not a
  cloud network client.
