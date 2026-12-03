import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'resource_database.dart';
import 'resource_file_store.dart';
import 'resource_models.dart';

part 'resource_library_sync.dart';

const _unchanged = Object();

/// The local authority for Resource metadata and stored file bytes.
final class ResourceLibrary {
  ResourceLibrary._(this._db, this._files);

  final ResourceDatabase _db;
  final ResourceFileStore _files;

  static const defaultMaxFileBytes = 50 * 1024 * 1024;

  static Future<ResourceResult<ResourceLibrary>> open(
    Directory directory, {
    int maxFileBytes = defaultMaxFileBytes,
  }) => openResourceLibrary(directory, maxFileBytes: maxFileBytes);

  Future<void>? _closing;

  Future<void> close() => _closing ??= _db.close();

  Future<ResourceResult<List<Resource>>> list({
    ResourceKind? kind,
    List<String> tags = const [],
  }) => _result(() async {
    final filters = _tags(tags).map((tag) => tag.toLowerCase()).toSet();
    return [
      for (final row in await _liveRows(kind).get())
        if (_decodedTags(row)
            .map((tag) => tag.toLowerCase())
            .toSet()
            .containsAll(filters))
          _fromRow(row),
    ];
  });

  Future<ResourceResult<List<Resource>>> findByName(String name) =>
      _result(() async {
        final target = name.trim().toLowerCase();
        return [
          for (final row in await _liveRows().get())
            if (row.name.toLowerCase() == target) _fromRow(row),
        ];
      });

  Future<ResourceResult<Resource>> get(String id) =>
      _result(() async => _fromRow(await _read(id)));

  Stream<ResourceResult<List<Resource>>> watch() async* {
    try {
      await for (final rows in _liveRows().watch()) {
        yield ResourceSuccess(rows.map(_fromRow).toList(growable: false));
      }
    } on Object {
      yield const ResourceFailure(ResourceFailureCode.ioFailure);
    }
  }

  Future<ResourceResult<Resource>> addFile({
    required ResourceKind kind,
    required String name,
    required ResourceFileInput file,
    String? description,
    List<String> tags = const [],
  }) => _add(kind, name, description, tags, file);

  Future<ResourceResult<Resource>> addColor({
    required String name,
    required ResourceColor value,
    String? description,
    List<String> tags = const [],
  }) => _add(ResourceKind.color, name, description, tags, value);

  Future<ResourceResult<Resource>> addText({
    required String name,
    required ResourceText value,
    String? description,
    List<String> tags = const [],
  }) => _add(ResourceKind.text, name, description, tags, value);

  Future<ResourceResult<Resource>> _add(
    ResourceKind kind,
    String name,
    String? description,
    List<String> tags,
    ResourceInput input,
  ) => _result(
    () => _write(() async {
      final trimmed = _name(name);
      _validateDescription(description);
      final validatedTags = _tags(tags);
      final value = await _storeValue(kind, input);
      final row = await _db
          .into(_db.resources)
          .insertReturning(
            ResourcesCompanion.insert(
              id: const Uuid().v4(),
              scope: Value(await _syncScope()),
              kind: kind.name,
              name: trimmed,
              description: Value(description),
              tags: jsonEncode(validatedTags),
              value: _encodedValue(value),
              version: 1,
              updatedAt: DateTime.now().toUtc().microsecondsSinceEpoch,
              fileSha256: Value(
                value is ResourceFileValue ? value.sha256 : null,
              ),
            ),
          );
      if (value is ResourceFileValue) {
        _files.onFileCommit?.call(FileCommitPoint.beforeCommit);
      }
      return _fromRow(row);
    }),
  );

  /// Replace supplied fields. Explicit null clears [description].
  Future<ResourceResult<Resource>> update(
    String id, {
    String? name,
    Object? description = _unchanged,
    List<String>? tags,
    ResourceInput? value,
  }) => _result(
    () => _write(() async {
      final row = await _read(id);
      final nextName = name == null ? row.name : _name(name);
      final nextDescription = identical(description, _unchanged)
          ? row.description
          : description;
      _validateDescription(nextDescription);
      final nextTags = tags == null ? row.tags : jsonEncode(_tags(tags));
      final changedValue = value == null
          ? null
          : await _storeValue(ResourceKind.values.byName(row.kind), value);
      final next = row.copyWith(
        name: nextName,
        description: Value(nextDescription as String?),
        tags: nextTags,
        value: changedValue == null ? row.value : _encodedValue(changedValue),
        fileSha256: Value(
          changedValue is ResourceFileValue
              ? changedValue.sha256
              : row.fileSha256,
        ),
        version: row.version + 1,
        updatedAt: DateTime.now().toUtc().microsecondsSinceEpoch,
        dirty: true,
        syncIssue: const Value(null),
      );
      await _db.update(_db.resources).replace(next);
      if (changedValue is ResourceFileValue) {
        _files.onFileCommit?.call(FileCommitPoint.beforeCommit);
      }
      return _fromRow(next);
    }),
  );

  Future<ResourceResult<void>> remove(String id) async =>
      switch (await removeIfVersion(id)) {
        ResourceSuccess() => const ResourceSuccess(null),
        ResourceFailure(:final code) => ResourceFailure(code),
      };

  /// Returns false when the reviewed Resource has changed.
  Future<ResourceResult<bool>> removeIfVersion(
    String id, {
    int? expectedVersion,
  }) => _result(
    () => _write(() async {
      final row = await _read(id);
      if (expectedVersion != null && row.version != expectedVersion) {
        return false;
      }
      await _db
          .update(_db.resources)
          .replace(
            row.copyWith(
              fileSha256: const Value(null),
              deleted: true,
              version: row.version + 1,
              updatedAt: DateTime.now().toUtc().microsecondsSinceEpoch,
              dirty: true,
            ),
          );
      return true;
    }),
  );

  Future<ResourceResult<String>> export(String id, Directory directory) =>
      _result(
        () => _write(() async {
          final resource = _fromRow(await _read(id));
          final value = resource.value;
          if (value is! ResourceFileValue) {
            throw const ResourceRejection(ResourceFailureCode.invalidValue);
          }
          return _files.export(value, directory);
        }),
      );

  Future<T> _write<T>(Future<T> Function() action) => _db.transaction(() async {
    // Hold SQLite's writer lock across file work and SQL commit. Other
    // connections cannot sweep a file while this transaction is staging it.
    await _db.customStatement('UPDATE resource SET dirty = dirty WHERE 0');
    return action();
  });

  Future<void> _sweep() => _write(() async {
    final referenced = await _db
        .customSelect(
          'SELECT DISTINCT file_sha256 FROM resource WHERE file_sha256 IS NOT NULL',
        )
        .get();
    final digests = {
      for (final row in referenced) row.read<String>('file_sha256'),
    };
    await _files.sweep(digests);
    await _db.customStatement(
      'DELETE FROM resourceFile WHERE sha256 NOT IN '
      '(SELECT file_sha256 FROM resource WHERE file_sha256 IS NOT NULL)',
    );
  });

  SimpleSelectStatement<$ResourcesTable, ResourceRow> _liveRows([
    ResourceKind? kind,
  ]) => _db.select(_db.resources)
    ..where(
      (row) =>
          row.deleted.equals(false) &
          (kind == null ? const Constant(true) : row.kind.equals(kind.name)),
    )
    ..orderBy([
      (row) => OrderingTerm.desc(row.updatedAt),
      (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
    ]);

  Future<ResourceRow> _read(String id) async {
    final query = _db.select(_db.resources)
      ..where((row) => row.id.equals(id) & row.deleted.equals(false));
    final row = await query.getSingleOrNull();
    if (row == null) {
      throw const ResourceRejection(ResourceFailureCode.notFound);
    }
    return row;
  }

  Future<ResourceValue> _storeValue(
    ResourceKind kind,
    ResourceInput input,
  ) async {
    switch (input) {
      case ResourceColor(:final hex)
          when kind == ResourceKind.color &&
              (hex.length == 7 || hex.length == 9) &&
              RegExp(r'^#[0-9a-fA-F]+$').firstMatch(hex)?.end == hex.length:
        return input;
      case ResourceText(:final text)
          when kind == ResourceKind.text &&
              utf8.encode(text).length <= 16 * 1024:
        return input;
      case ResourceFileInput(:final family, :final style)
          when kind != ResourceKind.color &&
              kind != ResourceKind.text &&
              (kind == ResourceKind.font
                  ? family != null && style != null
                  : family == null && style == null):
        final value = await _files.import(kind, input);
        await _db
            .into(_db.resourceFiles)
            .insert(
              ResourceFilesCompanion.insert(
                sha256: value.sha256,
                size: value.size,
                contentType: value.contentType,
                fileName: value.fileName,
              ),
              mode: InsertMode.insertOrIgnore,
            );
        return value;
      default:
        throw const ResourceRejection(ResourceFailureCode.invalidValue);
    }
  }
}

Future<ResourceResult<ResourceLibrary>> openResourceLibrary(
  Directory directory, {
  int maxFileBytes = ResourceLibrary.defaultMaxFileBytes,
  void Function(FileCommitPoint)? onFileCommit,
}) => _result(() async {
  if (maxFileBytes <= 0) {
    throw const ResourceRejection(ResourceFailureCode.invalidValue);
  }
  final type = await FileSystemEntity.type(directory.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    await directory.create(recursive: true);
  } else if (type != FileSystemEntityType.directory) {
    throw const ResourceRejection(ResourceFailureCode.ioFailure);
  }
  final root = Directory(await directory.resolveSymbolicLinks());
  final file = File(p.join(root.path, 'resources.sqlite'));
  for (final suffix in ['', '-journal', '-wal', '-shm']) {
    final entry = await FileSystemEntity.type(
      file.path + suffix,
      followLinks: false,
    );
    if (entry != FileSystemEntityType.notFound &&
        entry != FileSystemEntityType.file) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
  }
  final db = ResourceDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (db) {
        db.execute('PRAGMA busy_timeout = 10000');
        db.execute('PRAGMA foreign_keys = ON');
      },
    ),
  );
  final library = ResourceLibrary._(
    db,
    ResourceFileStore(root, maxFileBytes, onFileCommit),
  );
  try {
    await library._sweep();
    return library;
  } on Object {
    await library.close();
    rethrow;
  }
});

String _name(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.runes.length > 80) {
    throw const ResourceRejection(ResourceFailureCode.invalidName);
  }
  return trimmed;
}

void _validateDescription(Object? value) {
  if (value != null && (value is! String || value.runes.length > 500)) {
    throw const ResourceRejection(ResourceFailureCode.invalidValue);
  }
}

List<String> _tags(List<String> values) {
  final keys = <String>{};
  if (values.length > 16 ||
      values.any(
        (tag) =>
            tag.isEmpty ||
            tag.runes.length > 32 ||
            !keys.add(tag.toLowerCase()),
      )) {
    throw const ResourceRejection(ResourceFailureCode.invalidTags);
  }
  return List.of(values);
}

Future<ResourceResult<T>> _result<T>(Future<T> Function() action) async {
  try {
    return ResourceSuccess(await action());
  } on ResourceRejection catch (failure) {
    return ResourceFailure(failure.code);
  } on IOException {
    return const ResourceFailure(ResourceFailureCode.ioFailure);
  } on DriftRemoteException {
    return const ResourceFailure(ResourceFailureCode.ioFailure);
  } on SqliteException {
    return const ResourceFailure(ResourceFailureCode.ioFailure);
  } on FormatException {
    return const ResourceFailure(ResourceFailureCode.ioFailure);
  }
}

List<String> _decodedTags(ResourceRow row) =>
    (jsonDecode(row.tags) as List).cast<String>();

String _encodedValue(ResourceValue value) => jsonEncode(switch (value) {
  ResourceFileValue() => {
    'size': value.size,
    'contentType': value.contentType,
    'fileName': value.fileName,
    'family': value.family,
    'style': value.style,
  },
  ResourceColor() => {'hex': value.hex, 'role': value.role},
  ResourceText() => {'text': value.text},
});

Resource _fromRow(ResourceRow row) {
  final kind = ResourceKind.values.byName(row.kind);
  final value = jsonDecode(row.value) as Map<String, Object?>;
  return Resource(
    id: row.id,
    kind: kind,
    name: row.name,
    description: row.description,
    tags: _decodedTags(row),
    version: row.version,
    updatedAt: DateTime.fromMicrosecondsSinceEpoch(row.updatedAt, isUtc: true),
    value: switch (kind) {
      ResourceKind.color => ResourceColor(
        value['hex'] as String,
        role: value['role'] as String?,
      ),
      ResourceKind.text => ResourceText(value['text'] as String),
      _ => ResourceFileValue(
        sha256: row.fileSha256!,
        size: value['size'] as int,
        contentType: value['contentType'] as String,
        fileName: value['fileName'] as String,
        family: value['family'] as String?,
        style: value['style'] as String?,
      ),
    },
  );
}
