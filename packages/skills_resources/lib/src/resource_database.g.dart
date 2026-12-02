// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'resource_database.dart';

// ignore_for_file: type=lint
class $ResourceFilesTable extends ResourceFiles
    with TableInfo<$ResourceFilesTable, ResourceFileRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ResourceFilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
    'sha256',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentTypeMeta = const VerificationMeta(
    'contentType',
  );
  @override
  late final GeneratedColumn<String> contentType = GeneratedColumn<String>(
    'content_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta(
    'fileName',
  );
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [sha256, size, contentType, fileName];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'resourceFile';
  @override
  VerificationContext validateIntegrity(
    Insertable<ResourceFileRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    } else if (isInserting) {
      context.missing(_sha256Meta);
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeMeta);
    }
    if (data.containsKey('content_type')) {
      context.handle(
        _contentTypeMeta,
        contentType.isAcceptableOrUnknown(
          data['content_type']!,
          _contentTypeMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_contentTypeMeta);
    }
    if (data.containsKey('file_name')) {
      context.handle(
        _fileNameMeta,
        fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta),
      );
    } else if (isInserting) {
      context.missing(_fileNameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sha256};
  @override
  ResourceFileRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ResourceFileRow(
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sha256'],
      )!,
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      contentType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_type'],
      )!,
      fileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_name'],
      )!,
    );
  }

  @override
  $ResourceFilesTable createAlias(String alias) {
    return $ResourceFilesTable(attachedDatabase, alias);
  }
}

class ResourceFileRow extends DataClass implements Insertable<ResourceFileRow> {
  final String sha256;
  final int size;
  final String contentType;
  final String fileName;
  const ResourceFileRow({
    required this.sha256,
    required this.size,
    required this.contentType,
    required this.fileName,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['sha256'] = Variable<String>(sha256);
    map['size'] = Variable<int>(size);
    map['content_type'] = Variable<String>(contentType);
    map['file_name'] = Variable<String>(fileName);
    return map;
  }

  ResourceFilesCompanion toCompanion(bool nullToAbsent) {
    return ResourceFilesCompanion(
      sha256: Value(sha256),
      size: Value(size),
      contentType: Value(contentType),
      fileName: Value(fileName),
    );
  }

  factory ResourceFileRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ResourceFileRow(
      sha256: serializer.fromJson<String>(json['sha256']),
      size: serializer.fromJson<int>(json['size']),
      contentType: serializer.fromJson<String>(json['contentType']),
      fileName: serializer.fromJson<String>(json['fileName']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sha256': serializer.toJson<String>(sha256),
      'size': serializer.toJson<int>(size),
      'contentType': serializer.toJson<String>(contentType),
      'fileName': serializer.toJson<String>(fileName),
    };
  }

  ResourceFileRow copyWith({
    String? sha256,
    int? size,
    String? contentType,
    String? fileName,
  }) => ResourceFileRow(
    sha256: sha256 ?? this.sha256,
    size: size ?? this.size,
    contentType: contentType ?? this.contentType,
    fileName: fileName ?? this.fileName,
  );
  ResourceFileRow copyWithCompanion(ResourceFilesCompanion data) {
    return ResourceFileRow(
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      size: data.size.present ? data.size.value : this.size,
      contentType: data.contentType.present
          ? data.contentType.value
          : this.contentType,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ResourceFileRow(')
          ..write('sha256: $sha256, ')
          ..write('size: $size, ')
          ..write('contentType: $contentType, ')
          ..write('fileName: $fileName')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(sha256, size, contentType, fileName);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ResourceFileRow &&
          other.sha256 == this.sha256 &&
          other.size == this.size &&
          other.contentType == this.contentType &&
          other.fileName == this.fileName);
}

class ResourceFilesCompanion extends UpdateCompanion<ResourceFileRow> {
  final Value<String> sha256;
  final Value<int> size;
  final Value<String> contentType;
  final Value<String> fileName;
  final Value<int> rowid;
  const ResourceFilesCompanion({
    this.sha256 = const Value.absent(),
    this.size = const Value.absent(),
    this.contentType = const Value.absent(),
    this.fileName = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ResourceFilesCompanion.insert({
    required String sha256,
    required int size,
    required String contentType,
    required String fileName,
    this.rowid = const Value.absent(),
  }) : sha256 = Value(sha256),
       size = Value(size),
       contentType = Value(contentType),
       fileName = Value(fileName);
  static Insertable<ResourceFileRow> custom({
    Expression<String>? sha256,
    Expression<int>? size,
    Expression<String>? contentType,
    Expression<String>? fileName,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sha256 != null) 'sha256': sha256,
      if (size != null) 'size': size,
      if (contentType != null) 'content_type': contentType,
      if (fileName != null) 'file_name': fileName,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ResourceFilesCompanion copyWith({
    Value<String>? sha256,
    Value<int>? size,
    Value<String>? contentType,
    Value<String>? fileName,
    Value<int>? rowid,
  }) {
    return ResourceFilesCompanion(
      sha256: sha256 ?? this.sha256,
      size: size ?? this.size,
      contentType: contentType ?? this.contentType,
      fileName: fileName ?? this.fileName,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (contentType.present) {
      map['content_type'] = Variable<String>(contentType.value);
    }
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ResourceFilesCompanion(')
          ..write('sha256: $sha256, ')
          ..write('size: $size, ')
          ..write('contentType: $contentType, ')
          ..write('fileName: $fileName, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ResourcesTable extends Resources
    with TableInfo<$ResourcesTable, ResourceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ResourcesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _tagsMeta = const VerificationMeta('tags');
  @override
  late final GeneratedColumn<String> tags = GeneratedColumn<String>(
    'tags',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileSha256Meta = const VerificationMeta(
    'fileSha256',
  );
  @override
  late final GeneratedColumn<String> fileSha256 = GeneratedColumn<String>(
    'file_sha256',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES resourceFile (sha256)',
    ),
  );
  static const VerificationMeta _deletedMeta = const VerificationMeta(
    'deleted',
  );
  @override
  late final GeneratedColumn<bool> deleted = GeneratedColumn<bool>(
    'deleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("deleted" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _syncedVersionMeta = const VerificationMeta(
    'syncedVersion',
  );
  @override
  late final GeneratedColumn<int> syncedVersion = GeneratedColumn<int>(
    'synced_version',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _dirtyMeta = const VerificationMeta('dirty');
  @override
  late final GeneratedColumn<bool> dirty = GeneratedColumn<bool>(
    'dirty',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("dirty" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    name,
    description,
    tags,
    value,
    version,
    updatedAt,
    fileSha256,
    deleted,
    syncedVersion,
    dirty,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'resource';
  @override
  VerificationContext validateIntegrity(
    Insertable<ResourceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('tags')) {
      context.handle(
        _tagsMeta,
        tags.isAcceptableOrUnknown(data['tags']!, _tagsMeta),
      );
    } else if (isInserting) {
      context.missing(_tagsMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('file_sha256')) {
      context.handle(
        _fileSha256Meta,
        fileSha256.isAcceptableOrUnknown(data['file_sha256']!, _fileSha256Meta),
      );
    }
    if (data.containsKey('deleted')) {
      context.handle(
        _deletedMeta,
        deleted.isAcceptableOrUnknown(data['deleted']!, _deletedMeta),
      );
    }
    if (data.containsKey('synced_version')) {
      context.handle(
        _syncedVersionMeta,
        syncedVersion.isAcceptableOrUnknown(
          data['synced_version']!,
          _syncedVersionMeta,
        ),
      );
    }
    if (data.containsKey('dirty')) {
      context.handle(
        _dirtyMeta,
        dirty.isAcceptableOrUnknown(data['dirty']!, _dirtyMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ResourceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ResourceRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      tags: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tags'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      fileSha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_sha256'],
      ),
      deleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}deleted'],
      )!,
      syncedVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}synced_version'],
      ),
      dirty: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}dirty'],
      )!,
    );
  }

  @override
  $ResourcesTable createAlias(String alias) {
    return $ResourcesTable(attachedDatabase, alias);
  }
}

class ResourceRow extends DataClass implements Insertable<ResourceRow> {
  final String id;
  final String kind;
  final String name;
  final String? description;
  final String tags;
  final String value;
  final int version;
  final int updatedAt;
  final String? fileSha256;
  final bool deleted;
  final int? syncedVersion;
  final bool dirty;
  const ResourceRow({
    required this.id,
    required this.kind,
    required this.name,
    this.description,
    required this.tags,
    required this.value,
    required this.version,
    required this.updatedAt,
    this.fileSha256,
    required this.deleted,
    this.syncedVersion,
    required this.dirty,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    map['tags'] = Variable<String>(tags);
    map['value'] = Variable<String>(value);
    map['version'] = Variable<int>(version);
    map['updated_at'] = Variable<int>(updatedAt);
    if (!nullToAbsent || fileSha256 != null) {
      map['file_sha256'] = Variable<String>(fileSha256);
    }
    map['deleted'] = Variable<bool>(deleted);
    if (!nullToAbsent || syncedVersion != null) {
      map['synced_version'] = Variable<int>(syncedVersion);
    }
    map['dirty'] = Variable<bool>(dirty);
    return map;
  }

  ResourcesCompanion toCompanion(bool nullToAbsent) {
    return ResourcesCompanion(
      id: Value(id),
      kind: Value(kind),
      name: Value(name),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      tags: Value(tags),
      value: Value(value),
      version: Value(version),
      updatedAt: Value(updatedAt),
      fileSha256: fileSha256 == null && nullToAbsent
          ? const Value.absent()
          : Value(fileSha256),
      deleted: Value(deleted),
      syncedVersion: syncedVersion == null && nullToAbsent
          ? const Value.absent()
          : Value(syncedVersion),
      dirty: Value(dirty),
    );
  }

  factory ResourceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ResourceRow(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String?>(json['description']),
      tags: serializer.fromJson<String>(json['tags']),
      value: serializer.fromJson<String>(json['value']),
      version: serializer.fromJson<int>(json['version']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      fileSha256: serializer.fromJson<String?>(json['fileSha256']),
      deleted: serializer.fromJson<bool>(json['deleted']),
      syncedVersion: serializer.fromJson<int?>(json['syncedVersion']),
      dirty: serializer.fromJson<bool>(json['dirty']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String?>(description),
      'tags': serializer.toJson<String>(tags),
      'value': serializer.toJson<String>(value),
      'version': serializer.toJson<int>(version),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'fileSha256': serializer.toJson<String?>(fileSha256),
      'deleted': serializer.toJson<bool>(deleted),
      'syncedVersion': serializer.toJson<int?>(syncedVersion),
      'dirty': serializer.toJson<bool>(dirty),
    };
  }

  ResourceRow copyWith({
    String? id,
    String? kind,
    String? name,
    Value<String?> description = const Value.absent(),
    String? tags,
    String? value,
    int? version,
    int? updatedAt,
    Value<String?> fileSha256 = const Value.absent(),
    bool? deleted,
    Value<int?> syncedVersion = const Value.absent(),
    bool? dirty,
  }) => ResourceRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    name: name ?? this.name,
    description: description.present ? description.value : this.description,
    tags: tags ?? this.tags,
    value: value ?? this.value,
    version: version ?? this.version,
    updatedAt: updatedAt ?? this.updatedAt,
    fileSha256: fileSha256.present ? fileSha256.value : this.fileSha256,
    deleted: deleted ?? this.deleted,
    syncedVersion: syncedVersion.present
        ? syncedVersion.value
        : this.syncedVersion,
    dirty: dirty ?? this.dirty,
  );
  ResourceRow copyWithCompanion(ResourcesCompanion data) {
    return ResourceRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      name: data.name.present ? data.name.value : this.name,
      description: data.description.present
          ? data.description.value
          : this.description,
      tags: data.tags.present ? data.tags.value : this.tags,
      value: data.value.present ? data.value.value : this.value,
      version: data.version.present ? data.version.value : this.version,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      fileSha256: data.fileSha256.present
          ? data.fileSha256.value
          : this.fileSha256,
      deleted: data.deleted.present ? data.deleted.value : this.deleted,
      syncedVersion: data.syncedVersion.present
          ? data.syncedVersion.value
          : this.syncedVersion,
      dirty: data.dirty.present ? data.dirty.value : this.dirty,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ResourceRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('tags: $tags, ')
          ..write('value: $value, ')
          ..write('version: $version, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('fileSha256: $fileSha256, ')
          ..write('deleted: $deleted, ')
          ..write('syncedVersion: $syncedVersion, ')
          ..write('dirty: $dirty')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    name,
    description,
    tags,
    value,
    version,
    updatedAt,
    fileSha256,
    deleted,
    syncedVersion,
    dirty,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ResourceRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.name == this.name &&
          other.description == this.description &&
          other.tags == this.tags &&
          other.value == this.value &&
          other.version == this.version &&
          other.updatedAt == this.updatedAt &&
          other.fileSha256 == this.fileSha256 &&
          other.deleted == this.deleted &&
          other.syncedVersion == this.syncedVersion &&
          other.dirty == this.dirty);
}

class ResourcesCompanion extends UpdateCompanion<ResourceRow> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String> name;
  final Value<String?> description;
  final Value<String> tags;
  final Value<String> value;
  final Value<int> version;
  final Value<int> updatedAt;
  final Value<String?> fileSha256;
  final Value<bool> deleted;
  final Value<int?> syncedVersion;
  final Value<bool> dirty;
  final Value<int> rowid;
  const ResourcesCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.tags = const Value.absent(),
    this.value = const Value.absent(),
    this.version = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.fileSha256 = const Value.absent(),
    this.deleted = const Value.absent(),
    this.syncedVersion = const Value.absent(),
    this.dirty = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ResourcesCompanion.insert({
    required String id,
    required String kind,
    required String name,
    this.description = const Value.absent(),
    required String tags,
    required String value,
    required int version,
    required int updatedAt,
    this.fileSha256 = const Value.absent(),
    this.deleted = const Value.absent(),
    this.syncedVersion = const Value.absent(),
    this.dirty = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       name = Value(name),
       tags = Value(tags),
       value = Value(value),
       version = Value(version),
       updatedAt = Value(updatedAt);
  static Insertable<ResourceRow> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? tags,
    Expression<String>? value,
    Expression<int>? version,
    Expression<int>? updatedAt,
    Expression<String>? fileSha256,
    Expression<bool>? deleted,
    Expression<int>? syncedVersion,
    Expression<bool>? dirty,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (tags != null) 'tags': tags,
      if (value != null) 'value': value,
      if (version != null) 'version': version,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (fileSha256 != null) 'file_sha256': fileSha256,
      if (deleted != null) 'deleted': deleted,
      if (syncedVersion != null) 'synced_version': syncedVersion,
      if (dirty != null) 'dirty': dirty,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ResourcesCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String>? name,
    Value<String?>? description,
    Value<String>? tags,
    Value<String>? value,
    Value<int>? version,
    Value<int>? updatedAt,
    Value<String?>? fileSha256,
    Value<bool>? deleted,
    Value<int?>? syncedVersion,
    Value<bool>? dirty,
    Value<int>? rowid,
  }) {
    return ResourcesCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      name: name ?? this.name,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      value: value ?? this.value,
      version: version ?? this.version,
      updatedAt: updatedAt ?? this.updatedAt,
      fileSha256: fileSha256 ?? this.fileSha256,
      deleted: deleted ?? this.deleted,
      syncedVersion: syncedVersion ?? this.syncedVersion,
      dirty: dirty ?? this.dirty,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (tags.present) {
      map['tags'] = Variable<String>(tags.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (fileSha256.present) {
      map['file_sha256'] = Variable<String>(fileSha256.value);
    }
    if (deleted.present) {
      map['deleted'] = Variable<bool>(deleted.value);
    }
    if (syncedVersion.present) {
      map['synced_version'] = Variable<int>(syncedVersion.value);
    }
    if (dirty.present) {
      map['dirty'] = Variable<bool>(dirty.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ResourcesCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('tags: $tags, ')
          ..write('value: $value, ')
          ..write('version: $version, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('fileSha256: $fileSha256, ')
          ..write('deleted: $deleted, ')
          ..write('syncedVersion: $syncedVersion, ')
          ..write('dirty: $dirty, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$ResourceDatabase extends GeneratedDatabase {
  _$ResourceDatabase(QueryExecutor e) : super(e);
  $ResourceDatabaseManager get managers => $ResourceDatabaseManager(this);
  late final $ResourceFilesTable resourceFiles = $ResourceFilesTable(this);
  late final $ResourcesTable resources = $ResourcesTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    resourceFiles,
    resources,
  ];
}

typedef $$ResourceFilesTableCreateCompanionBuilder =
    ResourceFilesCompanion Function({
      required String sha256,
      required int size,
      required String contentType,
      required String fileName,
      Value<int> rowid,
    });
typedef $$ResourceFilesTableUpdateCompanionBuilder =
    ResourceFilesCompanion Function({
      Value<String> sha256,
      Value<int> size,
      Value<String> contentType,
      Value<String> fileName,
      Value<int> rowid,
    });

final class $$ResourceFilesTableReferences
    extends
        BaseReferences<
          _$ResourceDatabase,
          $ResourceFilesTable,
          ResourceFileRow
        > {
  $$ResourceFilesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MultiTypedResultKey<$ResourcesTable, List<ResourceRow>>
  _resourcesRefsTable(_$ResourceDatabase db) => MultiTypedResultKey.fromTable(
    db.resources,
    aliasName: 'resourceFile__sha256__resource__file_sha256',
  );

  $$ResourcesTableProcessedTableManager get resourcesRefs {
    final manager = $$ResourcesTableTableManager($_db, $_db.resources).filter(
      (f) => f.fileSha256.sha256.sqlEquals($_itemColumn<String>('sha256')!),
    );

    final cache = $_typedResult.readTableOrNull(_resourcesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$ResourceFilesTableFilterComposer
    extends Composer<_$ResourceDatabase, $ResourceFilesTable> {
  $$ResourceFilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contentType => $composableBuilder(
    column: $table.contentType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> resourcesRefs(
    Expression<bool> Function($$ResourcesTableFilterComposer f) f,
  ) {
    final $$ResourcesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sha256,
      referencedTable: $db.resources,
      getReferencedColumn: (t) => t.fileSha256,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ResourcesTableFilterComposer(
            $db: $db,
            $table: $db.resources,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ResourceFilesTableOrderingComposer
    extends Composer<_$ResourceDatabase, $ResourceFilesTable> {
  $$ResourceFilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contentType => $composableBuilder(
    column: $table.contentType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ResourceFilesTableAnnotationComposer
    extends Composer<_$ResourceDatabase, $ResourceFilesTable> {
  $$ResourceFilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<String> get contentType => $composableBuilder(
    column: $table.contentType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get fileName =>
      $composableBuilder(column: $table.fileName, builder: (column) => column);

  Expression<T> resourcesRefs<T extends Object>(
    Expression<T> Function($$ResourcesTableAnnotationComposer a) f,
  ) {
    final $$ResourcesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sha256,
      referencedTable: $db.resources,
      getReferencedColumn: (t) => t.fileSha256,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ResourcesTableAnnotationComposer(
            $db: $db,
            $table: $db.resources,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ResourceFilesTableTableManager
    extends
        RootTableManager<
          _$ResourceDatabase,
          $ResourceFilesTable,
          ResourceFileRow,
          $$ResourceFilesTableFilterComposer,
          $$ResourceFilesTableOrderingComposer,
          $$ResourceFilesTableAnnotationComposer,
          $$ResourceFilesTableCreateCompanionBuilder,
          $$ResourceFilesTableUpdateCompanionBuilder,
          (ResourceFileRow, $$ResourceFilesTableReferences),
          ResourceFileRow,
          PrefetchHooks Function({bool resourcesRefs})
        > {
  $$ResourceFilesTableTableManager(
    _$ResourceDatabase db,
    $ResourceFilesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ResourceFilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ResourceFilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ResourceFilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sha256 = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<String> contentType = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ResourceFilesCompanion(
                sha256: sha256,
                size: size,
                contentType: contentType,
                fileName: fileName,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sha256,
                required int size,
                required String contentType,
                required String fileName,
                Value<int> rowid = const Value.absent(),
              }) => ResourceFilesCompanion.insert(
                sha256: sha256,
                size: size,
                contentType: contentType,
                fileName: fileName,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$ResourceFilesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({resourcesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (resourcesRefs) db.resources],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (resourcesRefs)
                    await $_getPrefetchedData<
                      ResourceFileRow,
                      $ResourceFilesTable,
                      ResourceRow
                    >(
                      currentTable: table,
                      referencedTable: $$ResourceFilesTableReferences
                          ._resourcesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$ResourceFilesTableReferences(
                            db,
                            table,
                            p0,
                          ).resourcesRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where(
                            (e) => e.fileSha256 == item.sha256,
                          ),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ResourceFilesTableProcessedTableManager =
    ProcessedTableManager<
      _$ResourceDatabase,
      $ResourceFilesTable,
      ResourceFileRow,
      $$ResourceFilesTableFilterComposer,
      $$ResourceFilesTableOrderingComposer,
      $$ResourceFilesTableAnnotationComposer,
      $$ResourceFilesTableCreateCompanionBuilder,
      $$ResourceFilesTableUpdateCompanionBuilder,
      (ResourceFileRow, $$ResourceFilesTableReferences),
      ResourceFileRow,
      PrefetchHooks Function({bool resourcesRefs})
    >;
typedef $$ResourcesTableCreateCompanionBuilder = ResourcesCompanion Function({
  required String id,
  required String kind,
  required String name,
  Value<String?> description,
  required String tags,
  required String value,
  required int version,
  required int updatedAt,
  Value<String?> fileSha256,
  Value<bool> deleted,
  Value<int?> syncedVersion,
  Value<bool> dirty,
  Value<int> rowid,
});
typedef $$ResourcesTableUpdateCompanionBuilder = ResourcesCompanion Function({
  Value<String> id,
  Value<String> kind,
  Value<String> name,
  Value<String?> description,
  Value<String> tags,
  Value<String> value,
  Value<int> version,
  Value<int> updatedAt,
  Value<String?> fileSha256,
  Value<bool> deleted,
  Value<int?> syncedVersion,
  Value<bool> dirty,
  Value<int> rowid,
});

final class $$ResourcesTableReferences
    extends BaseReferences<_$ResourceDatabase, $ResourcesTable, ResourceRow> {
  $$ResourcesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ResourceFilesTable _fileSha256Table(_$ResourceDatabase db) => db
      .resourceFiles
      .createAlias('resource__file_sha256__resourceFile__sha256');

  $$ResourceFilesTableProcessedTableManager? get fileSha256 {
    final $_column = $_itemColumn<String>('file_sha256');
    if ($_column == null) return null;
    final manager = $$ResourceFilesTableTableManager(
      $_db,
      $_db.resourceFiles,
    ).filter((f) => f.sha256.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_fileSha256Table($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$ResourcesTableFilterComposer
    extends Composer<_$ResourceDatabase, $ResourcesTable> {
  $$ResourcesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get deleted => $composableBuilder(
    column: $table.deleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get syncedVersion => $composableBuilder(
    column: $table.syncedVersion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get dirty => $composableBuilder(
    column: $table.dirty,
    builder: (column) => ColumnFilters(column),
  );

  $$ResourceFilesTableFilterComposer get fileSha256 {
    final $$ResourceFilesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.fileSha256,
      referencedTable: $db.resourceFiles,
      getReferencedColumn: (t) => t.sha256,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ResourceFilesTableFilterComposer(
            $db: $db,
            $table: $db.resourceFiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ResourcesTableOrderingComposer
    extends Composer<_$ResourceDatabase, $ResourcesTable> {
  $$ResourcesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get deleted => $composableBuilder(
    column: $table.deleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get syncedVersion => $composableBuilder(
    column: $table.syncedVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get dirty => $composableBuilder(
    column: $table.dirty,
    builder: (column) => ColumnOrderings(column),
  );

  $$ResourceFilesTableOrderingComposer get fileSha256 {
    final $$ResourceFilesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.fileSha256,
      referencedTable: $db.resourceFiles,
      getReferencedColumn: (t) => t.sha256,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ResourceFilesTableOrderingComposer(
            $db: $db,
            $table: $db.resourceFiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ResourcesTableAnnotationComposer
    extends Composer<_$ResourceDatabase, $ResourcesTable> {
  $$ResourcesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  GeneratedColumn<String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get deleted =>
      $composableBuilder(column: $table.deleted, builder: (column) => column);

  GeneratedColumn<int> get syncedVersion => $composableBuilder(
    column: $table.syncedVersion,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get dirty =>
      $composableBuilder(column: $table.dirty, builder: (column) => column);

  $$ResourceFilesTableAnnotationComposer get fileSha256 {
    final $$ResourceFilesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.fileSha256,
      referencedTable: $db.resourceFiles,
      getReferencedColumn: (t) => t.sha256,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ResourceFilesTableAnnotationComposer(
            $db: $db,
            $table: $db.resourceFiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ResourcesTableTableManager
    extends
        RootTableManager<
          _$ResourceDatabase,
          $ResourcesTable,
          ResourceRow,
          $$ResourcesTableFilterComposer,
          $$ResourcesTableOrderingComposer,
          $$ResourcesTableAnnotationComposer,
          $$ResourcesTableCreateCompanionBuilder,
          $$ResourcesTableUpdateCompanionBuilder,
          (ResourceRow, $$ResourcesTableReferences),
          ResourceRow,
          PrefetchHooks Function({bool fileSha256})
        > {
  $$ResourcesTableTableManager(_$ResourceDatabase db, $ResourcesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ResourcesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ResourcesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ResourcesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> description = const Value.absent(),
                Value<String> tags = const Value.absent(),
                Value<String> value = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<String?> fileSha256 = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<int?> syncedVersion = const Value.absent(),
                Value<bool> dirty = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ResourcesCompanion(
                id: id,
                kind: kind,
                name: name,
                description: description,
                tags: tags,
                value: value,
                version: version,
                updatedAt: updatedAt,
                fileSha256: fileSha256,
                deleted: deleted,
                syncedVersion: syncedVersion,
                dirty: dirty,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                required String name,
                Value<String?> description = const Value.absent(),
                required String tags,
                required String value,
                required int version,
                required int updatedAt,
                Value<String?> fileSha256 = const Value.absent(),
                Value<bool> deleted = const Value.absent(),
                Value<int?> syncedVersion = const Value.absent(),
                Value<bool> dirty = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ResourcesCompanion.insert(
                id: id,
                kind: kind,
                name: name,
                description: description,
                tags: tags,
                value: value,
                version: version,
                updatedAt: updatedAt,
                fileSha256: fileSha256,
                deleted: deleted,
                syncedVersion: syncedVersion,
                dirty: dirty,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$ResourcesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({fileSha256 = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (fileSha256) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.fileSha256,
                        referencedTable: $$ResourcesTableReferences
                            ._fileSha256Table(db),
                        referencedColumn: $$ResourcesTableReferences
                            ._fileSha256Table(db)
                            .sha256,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ResourcesTableProcessedTableManager =
    ProcessedTableManager<
      _$ResourceDatabase,
      $ResourcesTable,
      ResourceRow,
      $$ResourcesTableFilterComposer,
      $$ResourcesTableOrderingComposer,
      $$ResourcesTableAnnotationComposer,
      $$ResourcesTableCreateCompanionBuilder,
      $$ResourcesTableUpdateCompanionBuilder,
      (ResourceRow, $$ResourcesTableReferences),
      ResourceRow,
      PrefetchHooks Function({bool fileSha256})
    >;

class $ResourceDatabaseManager {
  final _$ResourceDatabase _db;
  $ResourceDatabaseManager(this._db);
  $$ResourceFilesTableTableManager get resourceFiles =>
      $$ResourceFilesTableTableManager(_db, _db.resourceFiles);
  $$ResourcesTableTableManager get resources =>
      $$ResourcesTableTableManager(_db, _db.resources);
}
