# Follow-up: show both versions after resolving a sync conflict

Status: needs a history contract; not part of T45.

The real-Workspace App test `published history after Sync conflict choosing
current` confirms that keeping this device's version lists the local content
but does not list the incoming content. The matching `choosing incoming` test
confirms that the local content remains listed and the incoming content appears
as the published merge. Both tests use the public published-history query,
which delegates to `WorkspaceHistoryReader.readPublishedHistory`, after resolving
through the App repository and publishing.

Git ancestry alone is not evidence that both choices appear in history. T45
removes that promise from the conflict subtitle. No history behavior changed.

Before implementation, decide how to expose both parent versions in the history
list without confusing a received revision with a local published operation.
Keep this a general Workspace history concern, not a Cloud-specific engine API.
