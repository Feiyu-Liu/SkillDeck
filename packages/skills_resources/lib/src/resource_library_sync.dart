part of 'resource_library.dart';

typedef LocalResourceSyncRow = ({
  String id,
  String remoteId,
  Resource? resource,
  int revision,
  int? syncedVersion,
  DateTime updatedAt,
  bool dirty,
  bool held,
  bool createAttempted,
  String? issue,
});

/// Storage operations for the App adapter. Each mutation uses the same writer
/// transaction as edits made locally.
extension ResourceLibrarySync on ResourceLibrary {
  Future<void> selectSyncAccount(String scope) => _write(() async {
    if (await _syncScope() == scope) return;
    await (_db.update(_db.resources)
          ..where((row) => row.scope.isNull() & row.held.equals(false)))
        .write(ResourcesCompanion(scope: Value(scope)));
    await (_db.update(
      _db.resources,
    )..where((row) => row.scope.equals(scope))).write(
      const ResourcesCompanion(held: Value(false), listed: Value(false)),
    );
    await (_db.update(_db.resources)
          ..where((row) => row.scope.isNotValue(scope)))
        .write(const ResourcesCompanion(held: Value(true)));
    await _db
        .into(_db.resourceCheckpoints)
        .insertOnConflictUpdate(
          ResourceCheckpointsCompanion.insert(
            id: const Value(1),
            scope: scope,
            listing: true,
            cursor: const Value(null),
            catchingUp: const Value(false),
          ),
        );
  });

  Future<String?> _syncScope() async =>
      (await _db.select(_db.resourceCheckpoints).getSingleOrNull())?.scope;

  Future<({String? cursor, bool listing, bool catchingUp})>
  resourceCheckpoint() async {
    final state = await _db.select(_db.resourceCheckpoints).getSingle();
    return (
      cursor: state.cursor,
      listing: state.listing,
      catchingUp: state.catchingUp,
    );
  }

  Future<void> restartResourceListing() => _write(() async {
    await (_db.update(_db.resources)..where((row) => row.held.equals(false)))
        .write(const ResourcesCompanion(listed: Value(false)));
    await _db
        .update(_db.resourceCheckpoints)
        .write(
          const ResourceCheckpointsCompanion(
            cursor: Value(null),
            listing: Value(true),
            catchingUp: Value(false),
          ),
        );
  });

  Future<void> checkpointResources(
    String cursor, {
    required bool finishListing,
    required bool catchingUp,
  }) => _write(() async {
    if (finishListing) {
      await (_db.delete(_db.resources)..where(
            (row) =>
                row.syncedVersion.isNotNull() &
                row.held.equals(false) &
                row.dirty.equals(false) &
                row.listed.equals(false),
          ))
          .go();
    }
    await _db
        .update(_db.resourceCheckpoints)
        .write(
          ResourceCheckpointsCompanion(
            cursor: Value(cursor),
            catchingUp: Value(catchingUp),
            listing: finishListing ? const Value(false) : const Value.absent(),
          ),
        );
  });

  Future<ResourceRow?> _syncRead(String id) => (_db.select(
    _db.resources,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  LocalResourceSyncRow _syncView(ResourceRow row) => (
    id: row.id,
    remoteId: row.remoteId ?? row.id,
    resource: row.deleted ? null : _fromRow(row),
    revision: row.version,
    syncedVersion: row.syncedVersion == 0 ? null : row.syncedVersion,
    createAttempted: row.syncedVersion == 0,
    updatedAt: DateTime.fromMicrosecondsSinceEpoch(row.updatedAt, isUtc: true),
    dirty: row.dirty,
    held: row.held,
    issue: row.syncIssue,
  );

  Future<LocalResourceSyncRow?> resourceSyncRow(String id) async {
    final row = await _syncRead(id);
    return row == null ? null : _syncView(row);
  }

  Future<LocalResourceSyncRow?> resourceSyncRemoteRow(String remoteId) async {
    final alias = await _syncAlias(remoteId);
    final row = alias ?? await _syncRead(remoteId);
    return row == null ? null : _syncView(row);
  }

  Future<ResourceRow?> _syncAlias(String remoteId) =>
      (_db.select(_db.resources)..where(
            (row) => row.held.equals(false) & row.remoteId.equals(remoteId),
          ))
          .getSingleOrNull();

  Future<List<LocalResourceSyncRow>> dirtyResources() async {
    final rows =
        await (_db.select(_db.resources)
              ..where((row) => row.dirty.equals(true) & row.held.equals(false))
              ..orderBy([
                (row) => OrderingTerm.asc(row.updatedAt),
                (row) => OrderingTerm.asc(row.id),
              ]))
            .get();
    return rows.map(_syncView).toList();
  }

  Stream<List<LocalResourceSyncRow>> watchResourceSyncRows() => _db
      .select(_db.resources)
      .watch()
      .map((rows) => rows.map(_syncView).toList());

  Future<File?> resourceSyncFile(String sha, int size) =>
      _files.verifiedFile(sha, size);

  // Cloud versions start at one. Zero records an unacknowledged create,
  // so a later local delete can still remove a committed remote version 1.
  Future<bool> markResourceCreating(String id, int revision) =>
      _write(() async {
        final row = await _syncRead(id);
        if (row == null || row.deleted || row.held || row.version != revision) {
          return false;
        }
        await _db
            .update(_db.resources)
            .replace(row.copyWith(syncedVersion: const Value(0)));
        return true;
      });

  Future<void> markResourceSyncIssue(String id, int revision, String issue) =>
      _write(() async {
        await (_db.update(
              _db.resources,
            )..where((row) => row.id.equals(id) & row.version.equals(revision)))
            .write(ResourcesCompanion(syncIssue: Value(issue)));
      });

  Future<void> acknowledgeResource(String id, int revision, int? version) =>
      _write(() async {
        final row = await _syncRead(id);
        if (row == null ||
            row.held ||
            (version == null && row.version != revision)) {
          return;
        }
        if (row.version == revision && row.deleted) {
          await _db.delete(_db.resources).delete(row);
        } else {
          await _db
              .update(_db.resources)
              .replace(
                row.copyWith(
                  syncedVersion: Value(version),
                  dirty: row.version != revision,
                  syncIssue: const Value(null),
                ),
              );
        }
      });

  /// A conflict copy and its incoming row commit together. The version guard
  /// preserves edits made while an incoming file was downloading.
  Future<String?> applyResourceSync({
    required String id,
    required int? expectedRevision,
    String? remoteId,
    required int? syncedVersion,
    required Resource? incoming,
    File? downloaded,
    bool resolveConflict = false,
    bool copyLocal = false,
    String? suffix,
  }) => _write(() async {
    final row = await _syncRead(id);
    if (row?.version != expectedRevision) return null;
    final foreign =
        row != null &&
        (row.held ||
            (remoteId != null && (row.remoteId ?? row.id) != remoteId));
    if (foreign && (incoming == null || _sameResource(row, incoming))) {
      return null;
    }
    if (row != null && !foreign && !resolveConflict && row.dirty) return null;
    if (row != null &&
        !foreign &&
        !row.deleted &&
        !resolveConflict &&
        incoming != null &&
        row.syncedVersion == syncedVersion) {
      if (!row.listed) {
        await _db.update(_db.resources).replace(row.copyWith(listed: true));
      }
      return null;
    }

    String? copied;
    if (row != null && !row.deleted && copyLocal) {
      copied = const Uuid().v4();
      final name = suffix == null
          ? row.name
          : String.fromCharCodes(row.name.runes.take(80 - suffix.runes.length))
                    .trimRight() +
                suffix;
      await _db
          .into(_db.resources)
          .insert(
            row.copyWith(
              id: copied,
              name: name,
              version: 1,
              syncedVersion: const Value(null),
              dirty: true,
              remoteId: const Value(null),
              listed: false,
              syncIssue: const Value(null),
            ),
          );
    }

    if (incoming == null) {
      if (row != null) await _db.delete(_db.resources).delete(row);
      return copied;
    }
    final targetId = foreign ? const Uuid().v4() : id;
    final remoteAlias = foreign ? remoteId ?? id : row?.remoteId;
    final value = incoming.value;
    String? sha;
    if (value is ResourceFileValue) {
      sha = value.sha256;
      await _files.importSynced(value, downloaded);
      await _db
          .into(_db.resourceFiles)
          .insert(
            ResourceFilesCompanion.insert(
              sha256: sha,
              size: value.size,
              contentType: value.contentType,
              fileName: value.fileName,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
    await _db
        .into(_db.resources)
        .insertOnConflictUpdate(
          ResourcesCompanion.insert(
            id: targetId,
            scope: Value(await _syncScope()),
            remoteId: Value(remoteAlias),
            kind: incoming.kind.name,
            name: incoming.name,
            description: Value(incoming.description),
            tags: jsonEncode(incoming.tags),
            value: _encodedValue(value),
            version: foreign ? 1 : (row?.version ?? 0) + 1,
            updatedAt: incoming.updatedAt.microsecondsSinceEpoch,
            fileSha256: Value(sha),
            syncedVersion: Value(syncedVersion),
            deleted: const Value(false),
            dirty: const Value(false),
            held: const Value(false),
            listed: const Value(true),
            syncIssue: const Value(null),
          ),
        );
    return copied;
  });
}

bool _sameResource(ResourceRow row, Resource incoming) =>
    !row.deleted &&
    row.kind == incoming.kind.name &&
    row.name == incoming.name &&
    row.description == incoming.description &&
    row.tags == jsonEncode(incoming.tags) &&
    row.value == _encodedValue(incoming.value) &&
    row.fileSha256 ==
        (switch (incoming.value) {
          ResourceFileValue(:final sha256) => sha256,
          _ => null,
        });
