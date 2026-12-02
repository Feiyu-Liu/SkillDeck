import 'package:drift/drift.dart';

part 'resource_database.g.dart';

@DataClassName('ResourceFileRow')
class ResourceFiles extends Table {
  @override
  String get tableName => 'resourceFile';

  TextColumn get sha256 => text()();
  IntColumn get size => integer()();
  TextColumn get contentType => text()();
  TextColumn get fileName => text()();

  @override
  Set<Column<Object>> get primaryKey => {sha256};
}

@DataClassName('ResourceRow')
class Resources extends Table {
  @override
  String get tableName => 'resource';

  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get tags => text()();
  TextColumn get value => text()();
  IntColumn get version => integer()();
  IntColumn get updatedAt => integer()();
  TextColumn get fileSha256 =>
      text().nullable().references(ResourceFiles, #sha256)();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  IntColumn get syncedVersion => integer().nullable()();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Resources, ResourceFiles])
class ResourceDatabase extends _$ResourceDatabase {
  ResourceDatabase(super.executor);

  @override
  int get schemaVersion => 1;
}
