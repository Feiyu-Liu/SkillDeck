# ExecPlan: T47 M8 preflight: two Devices on one Mac against the local service

Phase 1, milestone M8. App, client, and a locally running service. This card
qualifies as much of M8 as one unattended Mac can. The real dual-Mac run on
staging follows later, with the maintainer. Simplicity rules: see
`../execplan-template.md`.

## Set by the planner

### Goal

Run every Personal Sync scenario below with two real App instances ("Device A"
and "Device B") on one Mac, against the real service code running locally.
Record what happened. Fix only what blocks the run. Report everything else.

### Context

- **Read first:**
  - `../phase1-plan.md`, M8 and R3;
  - `../cloud-api-contract-v0.1.md` and `../cloud-api-contract-v0.2.md`;
  - the T43 and T44 cards for the expected texts;
  - `../validation/m7-app-personal-sync-2026-11-27.md` for how the App was
    run before.
- **The service:** the private service repository, branch
  `feat/cloud-personal-sync-20261115`, at its tip.
  - Run the local device worker (`npm run dev:device-auth` after the
    `migrate:*` scripts) at `http://127.0.0.1:8787`.
  - It prints the sign-in code to its console ("Local sign-in OTP"), so
    sign-in needs no mailbox. Use addresses under `example.test` only.
  - Do not deploy anything, and do not touch staging or production.
- **Two Devices on one Mac:** use the approach from the private service
  repository's `docs/auth-test-setup.md`. Each Device is a copied debug
  build with its own bundle identifier, so each has its own Application
  Support data and Keychain items. Build with
  `SKILLDECK_CLOUD_ENABLED=true` and
  `SKILLDECK_CLOUD_BASE_URL=http://127.0.0.1:8787`.

### Contract

#### Isolation (check before anything else)

- **Never touch the maintainer's real data:** the normal SkillDeck Workspace,
  its Keychain items, and the real Agent Skill folders such as
  `~/.claude/skills`, `~/.agents/skills`, and `~/.codex`.
- **Agent folders:** each Device's Agent catalog must point only into its own
  scratch root, for example `~/SkillDeckM8/device-a/agents/...`.
- **Prove it:** before the first scenario and after the last, record a listing
  with checksums of the real Agent folders and the normal Workspace
  directory. They must be identical.
- **If** a Device cannot be confined to its scratch root, stop the card and
  report. Do not continue.

#### Scenarios

Run them in order. For each, record:
- the steps;
- the expected result, citing the contract section or card it comes from;
- the observed result: Sync Status, attention text, history, and files on
  disk;
- pass, fail, or blocked.

"Offline" means the local service is stopped. Start it again to go online.

| # | Scenario | Expected |
| --- | --- | --- |
| 1 | A signs in, turns on sync, has three Skills (one from a public Git Source, one local, one with a note, a tag, and a favourite). B signs in to the same account. | B shows the new-Device sheet with three Skills. Activating them installs all three, with metadata. |
| 2 | Both online. A edits one Skill and publishes. | B receives the update with no attention state. History on B shows the new revision. |
| 3 | Offline. A and B edit different files of the same Skill and publish. Online. | Both converge on a merged revision with no attention state. |
| 4 | Offline. A and B edit the same file of the same Skill and publish. Online. | One Device shows `syncMergeConflict` with the T43 text. Resolving and publishing converges both. Record what the history list shows (see T45). |
| 5 | Offline. A and B update the same Git-sourced Skill to the same upstream revision. Online. (R3) | Both converge; no conflict; no duplicate revision. |
| 6 | B has a Draft on a Skill. A edits and publishes that Skill. | B shows `incomingDraft`. "Discard Draft and update" applies the update. |
| 7 | B has a Draft on a Skill. A removes that Skill. | B shows `removedWithDraft`. Run both actions on separate copies: "Keep on this device" and "Remove from this device". |
| 8 | Offline. A replaces a Skill's source. B edits the same Skill and publishes. Online. | B shows `sourceReplacedWithLocalChanges`. Run "Use the new source" and record the result. |
| 9 | A and B each create a different Skill with the same name, offline. Online. | The second one shows `slotOccupied`. Run "Keep this Skill" on one copy and "Replace with synced Skill" on another. |
| 10 | Offline. A and B edit the same Skill's note. Online. | One Device shows the note conflict (T44). Saving the combined text converges both. |
| 11 | A and B add tags offline until the vocabulary limit, then online. | The tag limit texts from T44 show; no data loss. |
| 12 | A adds a Skill larger than the pack bound (about 16 MB). | `tooLarge` with the T43 text. "Stop syncing" works. |
| 13 | Quit A while an upload is running. Reopen it. | A recovers: no duplicate Cloud entry, no stuck status. |
| 14 | B signs out, then signs in to a second account. | B keeps its local Skills. It does not show the first account's Skills as synced. Feed reset works (contract v0.1, cursor rules). |
| 15 | B signs back in to the first account. | B reconciles with no duplicates and no unexpected attention states. |

- **Time box:** if one scenario is blocked for more than 45 minutes, mark it
  blocked with what you saw, and go to the next.

#### Defects

- **Fix a defect only if it blocks the rest of the run,** and only in the
  Cloud client or App code:
  - one commit per fix, with a regression test;
  - no contract change, and no `skills_workspace` behaviour change.
- **Every other defect:** record it in the report with its scenario, steps,
  expected and observed results, and a guess at the cause marked as a guess.

### Acceptance

- **Report:** `../validation/m8-preflight-<date>.md`, containing:
  - build and service commit IDs;
  - the isolation proof;
  - one table row per scenario;
  - the defects;
  - what still needs the real dual-Mac run on staging.
- **Screenshots:** `../screenshots/T47/`, one per attention state actually
  reached, EN only, light only.
- **Gates:** for each fix, the App and `skills_cloud` gates from `CLAUDE.md`,
  each with its own exit code.
- **No secrets in evidence:** no sign-in codes, tokens, cookies, Keychain
  contents, or real email addresses in any file, log excerpt, or screenshot.
  Look at every screenshot before committing it.

### Scope fence

- **In scope:**
  - building and running the two test Devices;
  - the local service;
  - fixes that block the run, with tests;
  - the report and screenshots.
- **Out of scope:**
  - staging or production;
  - contract changes;
  - UI text changes, except to fix a text that differs from T43, T44, or the
    T45/T46 cards;
  - performance work.

### Stop and ask if

- Isolation cannot be proven.
- A scenario would need a contract change to pass. Record it, skip the
  scenario, and continue with the rest.

## Maintained by Codex

### Progress

Two isolated macOS App instances exercised scenarios 1–13 using the loopback
service and synthetic accounts. Scenario 14 reached native sign-out and the
authorization prompt. The isolation check stopped execution before the second
login. Scenario 15 remains unrun.

### Decision Log

- During the VM retry, two harmless guest-dialog probes failed to return the expected text. The SSH process reported no guest Accessibility trust. Raising the named UTM window on the host did not establish reliable keyboard input. We stopped the login retry before requesting another code. S14 remains blocked and S15 depends on it.

The maintainer approved a debug-only isolated entrypoint and a read-only
candidate-origin contract. The host Workspace changed during the initial run.
After the normal App exited, two matching scans established a new baseline.
The resumed run preserved all Workspace entries, but five Codex system Skill
files differed. The maintainer retained the original acceptance criterion and
directed that the qualification be recorded as failed.

### Surprises

A repeat apply replaced a merge-conflict action with an ordinary Draft action.
The fix and candidate-origin refinement are in `3b6bddd` and `a3543ce`.
The isolated entrypoint and its regression checks are in `f5faad7`.

### Follow-ups

The isolated VM rerun passed S1–13. After both Apps exited, all four protected roots matched baseline. S14 verified that signing out preserved all eleven Skills. The guest input automation could not complete a fresh login after expiry. Resume with a working input path for the active native form, verify the second account, then return to the first account in S15.

### Outcome

**T47 failed.** The preflight report records the per-scenario results and both
protected-directory comparisons. [Preflight report](../validation/m8-preflight-2026-11-29.md)
