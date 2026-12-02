import 'sync_outcome.dart';
import 'sync_metadata_state.dart';

/// Local mapping and observation cursors only; never an operation outbox.
abstract interface class SyncStateStore {
  Future<List<SyncLink>> links();
  Future<void> put(SyncLink link);
  Future<void> unlink(String managedSkillId);
  Future<String?> feedCursor();
  Future<void> setFeedCursor(String? cursor);
  Future<String?> workspaceCursor();
  Future<void> setWorkspaceCursor(String cursor);
  Future<Set<String>> exclusions();
  Future<void> setExcluded(String lineageId, bool excluded);
  Future<SyncMetadataState> metadataState();
  Future<void> setMetadataState(SyncMetadataState state);
}

final class SyncLink {
  const SyncLink({
    required this.managedSkillId,
    this.lineageId,
    this.clientKey,
    this.version = 0,
    this.generation = 1,
    this.effective,
    this.sourceEpoch,
    this.storeReleaseId,
    this.attentionAttempt,
    this.uploadBlockedByQuota = false,
  });
  final String managedSkillId;
  final String? lineageId, clientKey, effective;
  final String? sourceEpoch, storeReleaseId;
  final int version, generation;

  /// Last blocked comparison. [effective] above remains the last synced head.
  final ({int version, String? effective, SyncNeedsAttention outcome})?
  attentionAttempt;

  /// The latest upload was rejected by the account storage limit.
  final bool uploadBlockedByQuota;
}

/// One account/device scope. The App must supply a different store when accounts change.
final class InMemorySyncStateStore implements SyncStateStore {
  final _links = <String, SyncLink>{};
  final _excluded = <String>{};
  String? _feed, _workspace, _store;
  SyncMetadataState _metadata = const SyncMetadataState();
  @override
  Future<SyncMetadataState> metadataState() async => _metadata;
  @override
  Future<void> setMetadataState(SyncMetadataState state) async {
    _metadata = state;
  }

  @override
  Future<List<SyncLink>> links() async => List.unmodifiable(_links.values);
  @override
  Future<void> put(SyncLink link) async {
    _links[link.managedSkillId] = link;
  }

  @override
  Future<void> unlink(String managedSkillId) async {
    _links.remove(managedSkillId);
  }

  @override
  Future<String?> feedCursor() async => _feed;
  @override
  Future<void> setFeedCursor(String? cursor) async {
    _feed = cursor;
  }

  Future<String?> storeCursor() async => _store;

  Future<void> setStoreCursor(String cursor) async {
    _store = cursor;
  }

  @override
  Future<String?> workspaceCursor() async => _workspace;
  @override
  Future<void> setWorkspaceCursor(String cursor) async {
    _workspace = cursor;
  }

  @override
  Future<Set<String>> exclusions() async => Set.unmodifiable(_excluded);
  @override
  Future<void> setExcluded(String lineageId, bool excluded) async {
    if (excluded) {
      _excluded.add(lineageId);
    } else {
      _excluded.remove(lineageId);
    }
  }
}
