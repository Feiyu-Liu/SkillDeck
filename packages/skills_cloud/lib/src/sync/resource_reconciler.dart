import 'dart:io';

import '../api/cloud_api.dart';

typedef ResourceSyncCheckpoint = ({
  String? cursor,
  bool listing,
  bool catchingUp,
});
typedef SyncResourceRow = ({
  String id,
  String remoteId,
  ResourceSyncRecord? record,
  int revision,
  int? syncedVersion,
  bool createAttempted,
  bool dirty,
});

abstract interface class SyncResourceStore {
  Future<ResourceSyncCheckpoint> checkpoint();
  Future<void> restartListing();
  Future<void> saveCursor(
    String cursor, {
    required bool finishListing,
    required bool catchingUp,
  });
  Future<SyncResourceRow?> read(String id);
  Future<SyncResourceRow?> readRemote(String remoteId);
  Future<List<SyncResourceRow>> dirtyRows();
  Future<File?> verifiedFile(String sha, int size);
  Future<bool> markCreating(String id, int revision);
  Future<void> acknowledge(String id, int revision, int? version);
  Future<void> markIssue(String id, int revision, ResourceSyncError code);

  Future<String?> apply({
    required String id,
    required int? revision,
    required ResourceSyncRecord? record,
    File? downloaded,
    bool resolveConflict = false,
    bool copyLocal = false,
    String? suffix,
  });
}

final class ResourceReconciler {
  ResourceReconciler(this.api, this.store, this.scratchDirectory);

  final ResourceSyncApi api;
  final SyncResourceStore store;
  final Directory scratchDirectory;

  Future<ResourceSyncFailure<void>?> reconcile({
    required String conflictSuffix,
    required bool Function() active,
  }) async {
    try {
      await _pull(active);
      final rows = await store.dirtyRows();
      for (var i = 0; i < rows.length; i++) {
        if (!active()) break;
        final row = await store.read(rows[i].id);
        if (row == null || !row.dirty) continue;
        try {
          final copy = await _push(row, conflictSuffix, active);
          if (copy != null) {
            final row = await store.read(copy);
            if (row != null) rows.add(row);
          }
        } on ResourceSyncFailure<void> catch (failure) {
          switch (failure.code) {
            case ResourceSyncError.quotaExceeded:
            case ResourceSyncError.fileTooLarge:
            case ResourceSyncError.storageLimitReached:
            case ResourceSyncError.invalidRequest:
            case ResourceSyncError.digestMismatch:
              if (active()) {
                await store.markIssue(row.id, row.revision, failure.code);
              }
            default:
              rethrow;
          }
        }
      }
      return null;
    } on ResourceSyncFailure<void> catch (failure) {
      return failure;
    }
  }

  Future<void> _pull(bool Function() active) async {
    var state = await store.checkpoint();
    var restarted = false;
    while (active()) {
      final response = await api.changes(state.cursor);
      if (!active()) return;
      if (response
          case ResourceSyncFailure(code: ResourceSyncError.cursorExpired)
          when state.cursor != null && !restarted) {
        await store.restartListing();
        restarted = true;
        state = (cursor: null, listing: true, catchingUp: false);
        continue;
      }
      final page = _value(response);
      if (page.more && page.nextCursor == state.cursor) {
        throw const ResourceSyncFailure<void>(ResourceSyncError.unavailable);
      }
      for (final record in page.changes) {
        if (!active()) return;
        final row = await store.readRemote(record.id);
        if (row?.dirty == true) continue;
        await _apply(row?.id ?? record.id, row?.revision, record, active);
      }
      if (!active()) return;
      // A row moved beyond the snapshot ceiling may only appear in the
      // incremental feed. Catch up before pruning unlisted rows.
      final startCatchUp = !page.more && state.listing && !state.catchingUp;
      final finishListing = !page.more && state.catchingUp;
      final catchingUp = !finishListing && (startCatchUp || state.catchingUp);
      await store.saveCursor(
        page.nextCursor,
        finishListing: finishListing,
        catchingUp: catchingUp,
      );
      if (!page.more && !startCatchUp) return;
      state = (
        cursor: page.nextCursor,
        listing: state.listing,
        catchingUp: catchingUp,
      );
    }
  }

  Future<String?> _push(
    SyncResourceRow row,
    String suffix,
    bool Function() active,
  ) async {
    final local = row.record;
    ResourceSyncResult<void> result;
    if (local == null) {
      // Version 1 is the only remote result an unacknowledged create can
      // leave behind. A newer row is resolved as a delete/edit conflict.
      final version = row.syncedVersion ?? (row.createAttempted ? 1 : null);
      if (version == null) {
        await store.acknowledge(row.id, row.revision, null);
        return null;
      }
      result = await api.delete(row.remoteId, version);
    } else {
      final sha = local.sha256;
      if (sha != null && !_value(await api.hasFile(sha))) {
        if (!active()) return null;
        await _upload(local);
      }
      if (!active()) return null;
      if (row.syncedVersion == null &&
          !await store.markCreating(row.id, row.revision)) {
        return null;
      }
      if (!active()) return null;
      var write = await api.put(local, row.syncedVersion);
      if (write case ResourceSyncFailure(code: ResourceSyncError.fileMissing)
          when sha != null && active()) {
        await _upload(local);
        if (!active()) return null;
        write = await api.put(local, row.syncedVersion);
      }
      if (write case ResourceSyncSuccess(:final value)) {
        await store.acknowledge(row.id, row.revision, value.version);
        return null;
      }
      result = write;
    }
    if (result is ResourceSyncSuccess<void>) {
      await store.acknowledge(row.id, row.revision, null);
      return null;
    }
    if (!active()) return null;
    final failure = result as ResourceSyncFailure<void>;
    if (failure.code != ResourceSyncError.staleVersion) throw failure;
    final remote = failure.current;
    if (remote != null && remote.id != row.remoteId) {
      throw const ResourceSyncFailure<void>(ResourceSyncError.unavailable);
    }
    final live = remote != null && !remote.deleted;
    if (local == null && !live) {
      await store.acknowledge(row.id, row.revision, null);
      return null;
    }
    if (local != null && live && local.sameContent(remote)) {
      await store.acknowledge(row.id, row.revision, remote.version);
      return null;
    }
    return _apply(
      row.id,
      row.revision,
      remote,
      active,
      resolveConflict: true,
      copyLocal: local != null,
      suffix: live ? suffix : null,
    );
  }

  Future<void> _upload(ResourceSyncRecord row) async {
    final sha = row.sha256!;
    final size = row.value['size'] as int;
    final file = await store.verifiedFile(sha, size);
    if (file == null) {
      throw const ResourceSyncFailure<void>(ResourceSyncError.digestMismatch);
    }
    _value(
      await api.uploadFile(sha, file, row.value['contentType'] as String, size),
    );
  }

  Future<String?> _apply(
    String id,
    int? revision,
    ResourceSyncRecord? record,
    bool Function() active, {
    bool resolveConflict = false,
    bool copyLocal = false,
    String? suffix,
  }) async {
    Directory? scratch;
    try {
      File? downloaded;
      if (record?.sha256 case final sha?) {
        final size = record!.value['size'] as int;
        if (await store.verifiedFile(sha, size) == null) {
          if (!active()) return null;
          await scratchDirectory.create(recursive: true);
          scratch = await scratchDirectory.createTemp('pull-');
          downloaded = File.fromUri(scratch.uri.resolve('file'));
          _value(await api.downloadFile(sha, downloaded, size));
        }
      }
      if (!active()) return null;
      return await store.apply(
        id: id,
        revision: revision,
        record: record,
        downloaded: downloaded,
        resolveConflict: resolveConflict,
        copyLocal: copyLocal,
        suffix: suffix,
      );
    } finally {
      await scratch?.delete(recursive: true);
    }
  }

  T _value<T>(ResourceSyncResult<T> result) => switch (result) {
    ResourceSyncSuccess(:final value) => value,
    final ResourceSyncFailure<T> failure => throw failure,
  };
}
