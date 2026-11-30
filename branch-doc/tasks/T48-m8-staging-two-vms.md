# ExecPlan: T48 M8 qualification on staging with two macOS virtual machines

Phase 1, milestone M8, final step. Runs after T47. Simplicity rules: see
`../execplan-template.md`.

## Set by the planner

### Goal

Qualify Personal Sync end to end on staging. Use two macOS virtual machines
("Device A" and "Device B"), each a real, separate Mac with its own Keychain,
network, and App install. This closes M8.

### Context

- **Read first:**
  - T47 and its report `../validation/m8-preflight-<date>.md`;
  - `../phase1-plan.md`, M8 and R3;
  - the private service repository's staging report from 2026-11-27.
- **Maintainer decisions, 2026-11-28:**
  - Codex may deploy the service to **staging only**.
  - Codex can obtain the sign-in codes itself.
- **Staging** is `cloud-staging.skilldeck.cc`. Production is not touched.

### Contract

#### Deploy

- **Code:** deploy the private service repository's
  `feat/cloud-personal-sync-20261115` tip to staging.
- **Migrations first:** apply every pending staging migration, including
  `0003_app_sign_in.sql` and `0004_app_sign_in_language.sql`, then deploy the
  Worker.
- **Record:**
  - the commit ID;
  - the Worker version ID;
  - the list of migrations applied.
- **Check after deploy:**
  - `/health` returns 200;
  - an unauthenticated session read returns 401.

#### Devices

- **Two macOS VMs.**
- **On each:** install an App build with `SKILLDECK_CLOUD_ENABLED=true` and
  `SKILLDECK_CLOUD_BASE_URL=https://cloud-staging.skilldeck.cc`, from the
  branch tip after T45–T47.
- **Real data:** only the VMs' own data. Nothing on the host Mac's real
  Workspace or Agent folders.
- **Sign-in:** use the App sign-in window (T37, T41) on both VMs. Run one in
  EN and one in ZH.

#### Scenarios

- **Rerun T47's scenarios 1–15 on the two VMs.**
  - "Offline" here means disconnecting that VM's network. It is not stopping
    the service.
  - Scenario 13 (quit during upload) and scenario 12 (a pack over the bound)
    must run against real storage.
- **Add these:**

| # | Scenario | Expected |
| --- | --- | --- |
| 16 | Restart both VMs, then open the App. | Both stay signed in, and sync resumes with no prompt. |
| 17 | Disconnect a VM's network, then click "Sign in" while signed out. | The network text from T41 shows; no window opens. |
| 18 | Revoke B's session from A, if the App offers it. Otherwise sign B out on the service by expiring its session. | B shows signed out on its next check, and keeps its local Skills. |
| 19 | Leave both running for one hour, idle, after a final change on A. | B has the change; there are no repeated errors in the logs. |

- **For each scenario, record:** steps, expected result with its source,
  observed result, and pass, fail, or blocked.
- **Any T47 defect that was not fixed:** confirm it still happens on staging,
  or that it does not.

#### Defects

- Same rule as T47: fix only what blocks the run, in client or App code, one
  commit per fix with a regression test.
- No contract change and no `skills_workspace` behaviour change. Record
  everything else.

### Acceptance

- **Report:** `../validation/m8-staging-<date>.md`, containing:
  - the deploy record;
  - the VM and macOS versions;
  - the App build commit;
  - one row per scenario;
  - the defects;
  - a final line, "M8: pass", "M8: pass with defects", or "M8: fail".
- **Screenshots:** `../screenshots/T48/`. Include:
  - one per attention state reached;
  - the sign-in page in EN and ZH.
- **No secrets in evidence:** no sign-in codes, email addresses, tokens,
  cookies, Keychain contents, or autofill menus. Look at every screenshot
  before committing it.
- **Gates:** for each fix, the App and `skills_cloud` gates from `CLAUDE.md`,
  each with its own exit code.
- **Public files:** never name the private repositories. Write "the private
  service repository" and "the staging Worker".

### Scope fence

- **In scope:**
  - the staging deploy and its migrations;
  - the VMs;
  - fixes that block the run;
  - the report and screenshots.
- **Out of scope:**
  - production;
  - contract changes;
  - new features;
  - the follow-ups already recorded.

### Stop and ask if

- A staging migration fails, or the deploy fails its checks. Do not retry
  destructively, and do not touch production.
- A scenario needs a contract change. Record it, skip it, and continue.

## Maintained by Codex

### Progress

- 2026-11-29: deployed the existing private service tip to staging after a
  successful build/dry-run; no billing code exists in that deployment.
- Identity D1 migrations list returned `[]` (exit 0); 0003/0004 already applied.
- Worker version `ee247f21-9849-4d53-9a59-a55d5c640558`, source commit
  `5f4e7f0c1cc8e95fbee9e608fc59204d64d4c6aa`.

### Decision Log

- Device B is reachable on its new DHCP address and runs macOS 27.0.
  Device A's disk backing handles were revoked. Graceful UTM shutdown was
  requested and the original process remained active. The maintainer started
  Device A, and trusted SSH now works for both VMs.

- 2026-11-29: Maintainer approved adding /health and checking anonymous get-session as 200 null plus protected library as 401. The pre-billing health repair at `a286b42` was deployed on staging. Health returned 200, anonymous get-session returned 200 null and protected library returned 401.

- The initial deployment failed the original checks: `/health` is 404; anonymous
  `/api/auth/get-session` is 200 with `null`; anonymous `/v0/library` is 401.
  The deployed device Worker has no health route (the legacy Worker does).
  Requested permission to add health and preserve Better Auth's established
  anonymous-session response, checking protected library authorization instead.
  Qualification resumed after the approved repair passed the checks.

### Surprises

- Both previously supplied VM SSH addresses timed out in read-only preflight.
  The restarted VMs obtained new DHCP addresses and now pass the staging
  health check.

### Follow-ups

- Guest A retained its authenticated session and resumed sync after a verified reboot. Guest B retained its original account and completed an authenticated Feed Check after its reboot. The first reviewed native attention screenshot records the actual size limit warning on A.

### Outcome

All 19 staging scenarios passed. On 2026-11-30, Device B used a fresh
Workspace to receive three Skills and activate all three through the native
new-device chooser. B then signed out, switched from the three-Skill account
to the eight-Skill account, and returned to its starting account. Both native
sign-in languages have reviewed screenshots. The [staging report](../validation/m8-staging-2026-11-29.md)
records the results. M8 passed with defects after the T47 VM rerun met the isolation criterion. The guest rendering crash remains open.
