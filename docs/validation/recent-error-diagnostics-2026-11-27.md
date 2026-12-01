# Recent error diagnostics and recovery validation

## Findings and changes

The November 6–27 Matomo review found recurring source inspection failures and
isolated bootstrap/adoption failures. Telemetry cannot identify the original
source, directory, database or exception.

Git transport timeout classification was lost when a libgit2 failure crossed
the source adapter and the public facade mapped it to gitFailed. The adapter
now preserves timedOut=true. Invalid transport output retains the bounded
gitFailureKind=invalidOutput marker. Public error codes remain compatible.

The App maps these contexts into dimension 7 using a closed vocabulary.

| Public error | Allowed telemetry suffixes |
| --- | --- |
| gitFailed | timeout, network, certificate, tls, refNotFound, proxy, invalidOutput, other |
| invalidSkill | Existing adoption content categories, selected from the source reason |
| migrationFailed | controlPlaneOpenFailed, other |
| recoveryFailed | journalRecoveryFailed, revisionReferenceReconciliationFailed, materializationReconciliationFailed, other |

The existing operationFailed and occupied-target diagnostics continue to apply.
Unknown context becomes other. Paths, URLs, stderr and exception text are never
interpolated into the new telemetry. New events need a release containing this
change. Historical events cannot be enriched retrospectively.

## Original branch verification

These results were collected on baseline 05e07ab plus the diagnostic change.
That baseline includes Cloud work. Only the six diagnostic/report files were
subsequently cherry-picked onto main e8c5f47. Main verification is recorded below.

- macOS Workspace full suite passed 1,677 tests with one skip. Line coverage was
  89.26% (21,019 / 23,548), exceeding the 85% gate.
- After adding timeout coverage to the facade mapping matrix, all 44 read-handler
  tests passed.
- App telemetry and external-adoption view-model suites passed all 53 tests,
  including dimension 7 serialization and sensitive-context exclusion.
- Both packages passed static analysis.
- Hot reload was attempted. The temporary test DTD had exited and there was no
  running debug App available.

- Windows passed 77 focused tests using the native build on windows-env.
  Coverage included schema migration/rollback, fresh-workspace and WAL
  recovery, lock acquisition/release, recovery-pack Unicode paths and corrupt
  Store restoration, source adapter diagnostics and real libgit2 transport.
  The remote Flutter SDK is 3.47.5. Package resolution used --no-example
  because the example App requires Flutter >=3.50.0.
- Linux passed all 40 migration, source-adapter, fresh-workspace recovery and
  lock tests on Dart 3.11.5.
- Remote test archives initially included macOS AppleDouble metadata, which
  CMake treated as source. Clean archives were rebuilt with COPYFILE_DISABLE=1
  and --no-xattrs. SQLite release binaries were transferred from their official
  download URLs after remote download failures. The package hook verifies their
  expected SHA-256 before using the cache.

## Limits and follow-up

The failing 1.0.9+20 user database is unavailable. Historical schema fixtures
exercise supported upgrade behavior, but cannot establish that user's root
cause. The Chinese recovery-pack path bug was already fixed in PR #92.
Remaining long repository-path limits have an existing issue.

repositoryBusy was followed by successful bootstrap for the affected visitor.
directoryWithContent protects occupied data. Neither observation justifies
removing locking or allowing automatic replacement.

After release, group the new suffixes by platform and App version. Investigate
repeated network/certificate/TLS failures from their actual category and retain
the old coarse codes when comparing historical counts.

## Main integration verification

The diagnostic patch applies cleanly to main e8c5f47. No Cloud commits are
included in this integration.

- Dependencies resolved with PUB_HOSTED_URL=https://pub.dev and
  --enforce-lockfile. Tracked lockfiles are unchanged.
- Workspace and App strict analysis and whole-package format checks passed.
- Workspace completed all 176 test files with 1,585 passing tests and one skip.
  A serial run completed 1,274 tests before temporary compilation exhausted disk
  space. The remaining 36 files were rerun in five serial batches, all passing
  (41, 59, 106, 68 and 37 tests). Coverage combines the completed files.
- Filtered package coverage passed at 88.78% (19,814 / 22,319, minimum 85%).
- The native integration suite passed its one test.
- App analytics and external-adoption view-model suites passed all 53 tests.
- An earlier overlapping native integration invocation invalidated the shared
  native-assets mapping. That run was discarded and verification resumed with
  serial invocations. It did not identify a production regression.
- Remote Windows/Linux results above belong to the original branch baseline,
  not to an independently rebuilt main release.
