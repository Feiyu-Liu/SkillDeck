# M8 local preflight — 2026-11-29

**T47 isolated VM rerun passed 15/15.** The historical host run failed the checksum criterion. The VM used the same criterion and its four protected roots matched through the final account switch.

## Initial isolation checks

Inspected `SecureCloudSessionStore`: its MacOsOptions sets only
`usesDataProtectionKeychain: false`; the plugin defaults `accountName` to
`flutter_secure_storage_service`. The item key contains only the origin.
Two copied bundles pointed at the same local origin therefore do not establish
separate Keychain service/account namespaces. No Keychain contents were read.

`SkillsManagerRuntime._diagnosticRepository` also leaves `agentHomePath`
unset. Changing the bundle identifier does not redirect built-in Agent roots.
The referenced setup describes an older single auth-only test, not isolation
proof for two current sync-capable App instances.

These findings stopped the preflight until the maintainer approved the isolated
entrypoint described below.

## Historical host scenarios

| Scenario | Result | Reason |
| --- | --- | --- |
| 1 | pass | Both native sign-ins succeeded; B offered three Skills and activated all three in scratch Claude roots. Note, tag and favorite match. |
| 2 | pass | B shows Synced, its activation bytes match A’s new publication, and its published-history reader lists the new content hash. |
| 3 | pass with preparation caveat | Different-file offline publications converged to one hash with both files preserved. Offline cold-start session checks were retried explicitly before reconciliation. |
| 4 | initial fail; fixed rerun converged | D1 removed Resolve on repeat applies. After the adapter fix, real UI choice/Publish succeeded and both devices converged to B’s selected content. B history lists its own publication and the selected merged publication; the unselected incoming content is absent, matching T45. |
| 5 | pass | Both real Apps updated the historical PDF Git Source while Cloud was stopped, then converged to the identical Effective revision with no attention state. B history retains one update entry. |
| 6 | pass | B showed incomingDraft and real incoming diff; Discard Draft and update removed the scratch Draft, applied A’s bytes, and returned to Synced. |
| 7 | pass | Two independent copies showed removedWithDraft. Keep retained the Skill/Draft as Device Only; Remove deleted the Skill, Draft and scratch activation after confirmation. |
| 8 | Pass | With the loopback service stopped, A replaced the local `m8-note` source through the real App adapter, while B published different `body.md` bytes through the Workspace API. After restart, B showed the T43 `sourceReplacedWithLocalChanges` copy and the history replacement disclosure. Confirming Use new source changed B's version from `9021dcaa` to `73543ef3` and restored Synced. B’s original scratch activation remained and contained `Source replacement owner A.` Screenshot evidence includes attention and confirmation. |
| 9 | Pass | With the service stopped, both Apps installed and activated two pairs of different local fixtures with identical slot names. After A enrolled both online, B showed the T43 `slotOccupied` copy on both. Keep this Skill retained B’s own bytes and Device Only status. Replace with synced Skill showed the history-removal confirmation, restored Synced and kept the activation with A’s bytes. B’s former version was `02dbfc61` and its replacement was `a5e33bf2`. Screenshot evidence includes attention and confirmation. |
| 10 | Pass | The running Apps saved different `m8-note` notes through the App Command Host while the localhost service was stopped. On reconnection, the native UI showed T44’s note-conflict status while the content remained Synced. B’s Choose note dialog attributed both values and prefilled both separated by a blank line. Save note cleared B’s conflict, and both Apps’ Command Hosts returned identical combined text and unchanged content hash `73543ef3`. |
| 11 | Pass | While the local service was stopped, each App assigned 130 distinct synthetic tags plus the prior shared tag. Relaunching the acceptance Apps after the service resumed triggered reconciliation. The loopback service retained 256 live tags, and B showed the T44 vocabulary limit in Edit tag. A had 259 local tags and B had 258. Their intersection was 256 and union 261. Each kept all 130 of its own tags. |
| 12 | Pass | A installed and activated an 18 MiB incompressible local fixture. Turning on Sync to Cloud showed the T43 tooLarge message and Stop syncing. Confirming returned to Device Only. Both activated payload hashes matched the original scratch files. |
| 13 | Pass with interruption harness | The real App started uploading a 13,636,040-byte pack. A loopback relay stopped reading after 64 KiB so A could be terminated via SIGTERM while the request was incomplete. The relay confirmed the body was interrupted. After relaunch, A’s projected status was Synced and the real local service had one live lineage at generation 1 with a Head. The local Skill and content hash persisted. |
| 14 | Paused at the isolation gate | B signed out through native Settings and opened the localhost authorization session. A protected-directory comparison found five standard Codex system files different from the resumed baseline before any OTP was requested, so the account switch was paused. B’s first-account scratch Skill list had eight entries. |
| 15 | Not run | The resumed pass stopped during scenario 14. |

## Final decision

The maintainer declined a five-file exception. The first run had differences
in the normal Workspace. In the resumed run all 13,601 Workspace entries
matched, but five of the 83 Codex Skill entries differed from its resumed
baseline. Those files matched the original baseline again. Earlier writes
remain unattributed. The original acceptance criterion applies to both runs.

## Approved isolation repair and live proof

The maintainer approved the debug-only acceptance entrypoint. The normal bundle
is rejected by this entrypoint before opening preferences or a Workspace.
Each test bundle has a distinct identifier, scratch Workspace/Agent home,
Keychain service, and synthetic device label. Translation keys also use the
test Keychain service; telemetry is disabled.

- Bundles: `com.feiyuliu.skilldeck.m8a` and `com.feiyuliu.skilldeck.m8b`.
- Scratch roots: `/Users/Shared/SkillDeckM8/device-a` and `device-b`.
- Native isolation integration test: exit 0; separate sentinel values persisted
  under the same probe key in the two Keychain services, then were deleted.
  Real Workspace catalogs were also checked for scratch-only paths.
- Both running App Command Hosts returned 78 Agent roots each; all were under
  that Device's own scratch Agent home.
- Local service: `http://127.0.0.1:8787`, source `a286b42`; identity migrations
  0001–0004 and both local sync shards 0001–0005 applied successfully.
  Billing migration is absent from this checkout. `/health` returns 200.
- Full before-listing with file checksums is retained locally at
  `/tmp/t47-real-data-before.json`. It is not published because it lists the
  maintainer's real private skill folders and symlink destinations.

| Protected root alias | Entries | Before manifest SHA-256 |
| --- | --- | --- |
| agents-skills | 449 | `87af98e1fc1be4261c81ee09ad24bec7b163cd45dfafd747df0837525fd488e5` |
| claude-skills | 699 | `f57a8e81af0de8fd901ddb2a9d3ebd3b9f8845d00bd8d4b7d5cb36a10373cbc0` |
| codex-skills | 83 | `71476396b49a6ca67e23fd7e59149f441d114331824c852c6f703a2b144a51ba` |
| workspace | 13585 | `e194f480453e17d10422e168297aaa77633edb7627cd648df45c6291c5b019aa` |

### Scenario 1 fixture setup

A signed in through the real native App window with an `example.test` account.
Installed two local fixtures and public Git `vercel-labs/agent-skills` /
`web-design-guidelines`. All three showed Synced after enabling their individual
switches. B signed in and verified the three activations as described above.

Usability observation (not changed): All Agents + Global hides inactive Skills.
Enabling a scratch Agent and choosing that Agent's management view exposes them.
The popup itself does not appear in the native accessibility tree, so its
visible menu was selected using screenshot-grounded coordinates.

Fixture preparation for later scenarios uses `../../skilldeck-app/integration_test/support/m8_workspace_fixture.dart`
only while the owning acceptance App is closed. The helper opens only one of
the two explicit scratch Workspaces and uses public Workspace transactions; it
never edits SQLite or Revision Store internals. Current App/CLI do not expose a
general create-Draft action. This prepares domain state; it is not evidence of
a normal user-facing editing flow. Network reconciliation and review remain
in the two running real Apps.

Scenario 3 caveat: the fixture preparation required closed Apps. Opening both
while the service was stopped displayed the cached account with "Offline. Your
session could not be checked." Once the service returned, Try again restored
both without an OTP; no automatic cold-start-auth recovery pass is claimed.
The normal running-App offline case will be distinguished on the VMs.

### Blocking defect D1 — conflict action replaced by ordinary Draft action

Scenario 4 reproduced a same-file conflict whose UI became `incomingDraft`
instead of `syncMergeConflict`. The native candidate existed, but a repeat
apply returned the existing-Draft guard. The App adapter mapped that guard to
an ordinary Draft even when the snapshot held a conflicted Update Candidate.
This removed the Resolve action and blocked the conflict run.

Regression: both `published history after Sync conflict choosing current` and
`... choosing incoming` now repeat reconciliation before choosing. Both failed
with incomingDraft before the fix. The adapter now returns conflict review for
an existing conflicted content candidate, preserving ordinary Draft guards for
other cases. No engine/protocol change. Gates and real-device rerun pending.

Privacy-reviewed evidence: `../screenshots/T47/s04-conflict-misclassified-en-light.png`.

R3 fixture preparation: a loopback git:// fixture was rejected by the existing
Source transport (transportRejected); no transport policy was relaxed. Instead,
the public `anthropics/skills` PDF Skill was acquired at commit
`4e6907a33c3c0c9ce7c1836980546aaba78a34b5`. The fixture helper retains that
real historical pack while retargeting its Source descriptor to main through
RemoteSkillSourceReplacement, before enabling Cloud sync. This supplies a
reproducible old-Upstream starting point without changing a public repository.

Later fixture setup also invokes the existing public Workspace operations and
Cloud runtime enrollment/foreground methods in the running isolated App through
its own debugger. This avoids extra cold starts and does not bypass Workspace
transactions or send Cloud traffic through the engine. Choice/confirmation
interfaces remain actual UI actions. Debug endpoints are not evidence artifacts.

## Isolation check during scenario 11

The three protected Agent directories matched their baseline. The normal
Workspace changed from 13,585 to 13,603 entries: 22 added, 4 removed and 10
changed. The differences covered backups, repository copies, Revision Stores,
revision bundles and SQLite. Most current modification timestamps cluster
at 03:15:58–59 SGT. At inspection, each T47 process held four open Workspace
paths within its own scratch root. Neither held paths under the normal
Workspace or the protected Agent roots. A normal App process also held files
in the normal Workspace. The open-file snapshot cannot attribute earlier writes.

The task requires matching checksums. Test writers were stopped and the
loopback service remains offline. The isolation tests for the strengthened
scratch path guards passed (3 tests, exit 0). Targeted strict analysis also
passed (exit 0). This check still needs a baseline that remains quiet during
acceptance.

## Resumed baseline

After the maintainer exited the normal App, two independent scans matched on
all 13,601 Workspace entries and on all three Agent directories (449, 699,
and 83 entries). The remaining debug App process held no open files under
the real Workspace at inspection. This new baseline covers the resumed run.
Comparison with the original baseline remains recorded separately, including
five changed Codex Skill entries between the two baseline windows.

The resumed Workspace, Universal Agent Skills and Claude Code Skills matched the final listing exactly. The five differing Codex paths are regular files under the standard `.system` directory. They share a 16:37:39 Singapore modification timestamp, before scenario 14 started at 16:39:04. Each file returned to its exact original SHA-256 and byte count. The entire 83-entry Codex scope now matches the original listing. The before-scenario-14 and final comparison match each other across all four roots. The original Workspace comparison continues to show 37 differing entries after the normal App quit, with zero additional Workspace differences in the resumed pass. The two baseline sets and intermediate manifests remain separate. No attribution of the writes is claimed.

## Isolated macOS VM rerun

Two signed test bundles ran in a single macOS 27 guest with separate Workspace, Agent and Keychain namespaces. A fresh local Worker and database were reached through guest loopback at port 8787. Authentication used synthetic example.test accounts. The four protected roots matched at the initial checkpoints. A private filesystem trace recorded a test write with its writer. The original timed trace ended before its successor started. Boundary snapshots accompany the handoff.

Scenarios 1–3 and 5–13 have runtime evidence in this run. The initial chooser installed and activated all three fixtures, and metadata matched. The interrupted upload recovered one generation-1 Head with matching hashes. The original test bundles contained the adapter from before `3b6bddd`. They reproduced scenario 4’s old classification on a second reconciliation. After both isolated bundles were updated to `f5faad7`, B retained syncMergeConflict on repeated reconciliation, reported revisionMerge, and published the chosen content. A and B converged to the same hash, and B’s history included publishUpdateCandidate. Scenarios 1–13 passed in the isolated VM rerun. S14 verified that signing out preserved all eleven local Skills. The verification form expired. The guest input automation could not select the active login window. B never established a verified second-account session. That attempt stopped at S14.

After both Apps exited, the final manifest of all four protected roots matched the prelaunch manifest byte for byte (SHA-256 `e5d066b9886764c5c71ec29e087b29bfe7d59e4fda3c9b7a4426a89865a28873`). Both filesystem traces captured the probe write. Events naming protected paths in the captured segments were reads or queries. The matching boundary manifests cover the observed state on either side of the trace gap. Operations inside the gap are unknown.


### Final account-switch verification

| Scenario | Result | Observed on isolated B using the loopback service |
| --- | --- | --- |
| 14 | Pass | The second synthetic account completed native sign-in and obtained its own Feed cursor. Its library, links and attention list were empty. All 11 local IDs, slot keys and content hashes matched the primary baseline. |
| 15 | Pass | Native sign-in restored the primary account. All 11 local Skills, 9 sync links and 10 remote entries matched the baseline. Only the existing incomingDraft required attention. |

After App exit, the four-root manifest matched both the start of this retry and the original VM prelaunch manifest byte for byte. This comparison covers endpoint state. The earlier filesystem trace ended before this retry.
