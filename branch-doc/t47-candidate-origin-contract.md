# Proposed read-only candidate origin — T47 review follow-up

Approved on 2026-11-29. Implemented in a3543ce and independently reviewed.

## Problem

The current candidate summary cannot distinguish a source-update conflict from
an incoming-revision merge. Mapping every existing conflicted candidate to a
Cloud merge fixes repeated remote apply but can give an upstream candidate the
wrong “other device” choice. No additional UI text is proposed here.

## Minimal contract

Add `UpdateCandidateOrigin { sourceUpdate, revisionMerge }` to the existing
Workspace `UpdateCandidateResolutionReview` read result. Derive it from the
candidate's existing parent topology under its existing Store read permit:
source-update candidates have one parent, revision-merge candidates two.
`readMergeParent` already supplies this distinction during conflict resolution.
Expose no commit IDs, Cloud identifiers, credentials, or network operation.
No database migration or mutation behavior change.

Map the value into the existing App review model. When a content apply returns
the Draft guard, read that review: only `revisionMerge` preserves the conflict
review outcome. Ordinary Drafts and source-update candidates retain the prior
Draft-guard result. Preserve existing stale/read failures; do not inspect
private Store files from App code or acquire a nested shared lease inside an
exclusive Store operation.

## Acceptance

- Real remote merge retains Resolve across repeated checks and reopening.
- It retains the Publish step after a side is chosen.
- A real source-update conflict followed by a different remote content change
  is not labelled a two-device merge.
- An ordinary dirty Draft still produces incomingDraft.
- Workspace read/transaction suites, App adapter tests and relevant gates pass.

The maintainer approved this extension to T47. Focused tests covered both remote
merge choices, reopening, local source-update conflicts and ordinary dirty Drafts.

Validation used the committed dependency locks. The App suite passed 1,343
tests with two opt-in skips. Workspace native integration passed both tests.
Disk exhaustion interrupted the first Workspace coverage runs. The remaining
files and the two timed-out tests passed in targeted batches. Merged coverage
was 89.24% (21,545 of 24,143 lines).
