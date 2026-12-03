import 'dart:io';

import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_resources/skills_resources.dart';
import 'package:skills_manager/features/resources/data/resource_repository.dart';

final class ResourceSyncAdapter implements SyncResourceStore {
  ResourceSyncAdapter(ResourceRepository repository)
    : _library = repository.syncLibrary;

  final ResourceLibrary _library;

  Future<void> selectAccount(String scope) => _library.selectSyncAccount(scope);

  Stream<List<LocalResourceSyncRow>> watch() =>
      _library.watchResourceSyncRows();

  @override
  Future<ResourceSyncCheckpoint> checkpoint() => _library.resourceCheckpoint();

  @override
  Future<void> restartListing() => _library.restartResourceListing();

  @override
  Future<void> saveCursor(
    String cursor, {
    required bool finishListing,
    required bool catchingUp,
  }) => _library.checkpointResources(
    cursor,
    finishListing: finishListing,
    catchingUp: catchingUp,
  );

  @override
  Future<SyncResourceRow?> read(String id) async {
    final row = await _library.resourceSyncRow(id);
    return row == null ? null : _wireRow(row);
  }

  @override
  Future<SyncResourceRow?> readRemote(String remoteId) async {
    final row = await _library.resourceSyncRemoteRow(remoteId);
    return row == null
        ? null
        : _wireRow(row, matchesRemote: row.remoteId == remoteId);
  }

  @override
  Future<List<SyncResourceRow>> dirtyRows() async =>
      (await _library.dirtyResources()).map(_wireRow).toList();

  @override
  Future<File?> verifiedFile(String sha, int size) =>
      _library.resourceSyncFile(sha, size);

  @override
  Future<bool> markCreating(String id, int revision) =>
      _library.markResourceCreating(id, revision);

  @override
  Future<void> acknowledge(String id, int revision, int? version) =>
      _library.acknowledgeResource(id, revision, version);

  @override
  Future<void> markIssue(String id, int revision, ResourceSyncError code) =>
      _library.markResourceSyncIssue(id, revision, code.name);

  @override
  Future<String?> apply({
    required String id,
    required int? revision,
    required ResourceSyncRecord? record,
    File? downloaded,
    bool resolveConflict = false,
    bool copyLocal = false,
    String? suffix,
  }) => _library.applyResourceSync(
    id: id,
    expectedRevision: revision,
    remoteId: record?.id,
    syncedVersion: record?.version,
    incoming: record == null || record.deleted ? null : _resource(record),
    downloaded: downloaded,
    resolveConflict: resolveConflict,
    copyLocal: copyLocal,
    suffix: suffix,
  );
}

SyncResourceRow _wireRow(
  LocalResourceSyncRow row, {
  bool matchesRemote = true,
}) => (
  id: row.id,
  remoteId: row.remoteId,
  record: row.resource == null
      ? null
      : _wireRecord(row.resource!, row.remoteId),
  revision: row.revision,
  syncedVersion: row.syncedVersion,
  createAttempted: row.createAttempted,
  dirty: row.dirty && !row.held && matchesRemote,
);

ResourceSyncRecord _wireRecord(Resource resource, String remoteId) =>
    ResourceSyncRecord(
      id: remoteId,
      version: resource.version,
      updatedAt: resource.updatedAt,
      kind: resource.kind.name,
      name: resource.name,
      description: resource.description,
      tags: resource.tags,
      value: switch (resource.value) {
        ResourceText(:final text) => {'text': text},
        ResourceColor(:final hex, :final role) => {'hex': hex, 'role': ?role},
        ResourceFileValue(
          :final sha256,
          :final size,
          :final contentType,
          :final fileName,
          :final family,
          :final style,
        ) =>
          {
            'sha256': sha256,
            'size': size,
            'contentType': contentType,
            'fileName': fileName,
            'family': ?family,
            'style': ?style,
          },
      },
    );

Resource _resource(ResourceSyncRecord row) {
  final kind = ResourceKind.values.byName(row.kind!);
  final value = row.value;
  return Resource(
    id: row.id,
    kind: kind,
    name: row.name!,
    description: row.description,
    tags: row.tags,
    version: row.version,
    updatedAt: row.updatedAt,
    value: switch (kind) {
      ResourceKind.text => ResourceText(value['text'] as String),
      ResourceKind.color => ResourceColor(
        value['hex'] as String,
        role: value['role'] as String?,
      ),
      _ => ResourceFileValue(
        sha256: value['sha256'] as String,
        size: value['size'] as int,
        contentType: value['contentType'] as String,
        fileName: value['fileName'] as String,
        family: value['family'] as String?,
        style: value['style'] as String?,
      ),
    },
  );
}
