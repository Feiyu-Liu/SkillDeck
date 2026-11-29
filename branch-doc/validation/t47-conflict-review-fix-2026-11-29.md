# T47 blocking fix: keep conflict review after repeated applies

A same-file offline divergence created an Update Candidate, but a subsequent
apply returned the engine's existing-Draft guard. The App adapter exposed that
as incomingDraft and removed the Resolve action. This blocked scenario 4.

Only the App adapter changes: a content apply guarded by an existing conflicted
Update Candidate remains WorkspaceConflicted. Ordinary Draft guards and other
remote operation types keep their prior behavior. No Workspace/protocol change.

## Regression and gates

- Both real-Workspace history-choice tests now reconcile again before resolving.
  Before the fix: 2 failures (incomingDraft instead of syncMergeConflict).
- Adapter suite after fix: exit 0, 9 passed / 2 opt-in live-service skips.
- App full suite: exit 0, 1342 passed / 2 existing skips.
- App strict scoped analysis and format: exit 0.
- macOS desktop E2E: exit 0, 6 passed.
- Cloud locked pub resolution, format, strict analysis: each exit 0.
- Cloud full suite: exit 0, 166 passed.

## Native rerun

The existing isolated B process was attached through its own VM service. The
first incremental reload still exposed the old adapter body; this was verified
by reading the running method's source, not inferred from the screen. Refreshing
the edited source timestamp and reloading installed the fix; the running method
was verified again. An explicit runtime reconciliation retried the previously
cached incorrect attention state. This is not a claim of an automatic migration
of old attention caches.

B then displayed Resolve, offered both choices, accepted Keep this device's
version, exposed the separate Publish step, and returned to Synced. The UI steps
were performed in the real App, not the widget fixture. Private debug endpoints
and credentials are deliberately omitted.

The four T47 s04 screenshots (initial defect, corrected state, choices and
publish step) were visually inspected individually: no emails, personal names,
OTPs, tokens or autofill menus. Cross-device convergence/history is recorded in
the main preflight report when checked.
