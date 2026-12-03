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

  TextColumn get scope => text().nullable()();
  TextColumn get remoteId => text().nullable()();
  BoolColumn get held => boolean().withDefault(const Constant(false))();
  BoolColumn get listed => boolean().withDefault(const Constant(false))();
  TextColumn get syncIssue => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('ResourceCheckpoint')
class ResourceCheckpoints extends Table {
  IntColumn get id => integer()();
  TextColumn get scope => text()();
  TextColumn get cursor => text().nullable()();
  BoolColumn get listing => boolean()();
  BoolColumn get catchingUp => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Resources, ResourceFiles, ResourceCheckpoints])
class ResourceDatabase extends _$ResourceDatabase {
  ResourceDatabase(super.executor);

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(resources, resources.held);
        await m.addColumn(resources, resources.listed);
        await m.addColumn(resources, resources.syncIssue);
        await m.createTable(resourceCheckpoints);
      }
      if (from < 3) {
        await m.addColumn(resources, resources.scope);
        await m.addColumn(resources, resources.remoteId);
        // A v2 held row no longer carries evidence of which account owned it.
        await customStatement(
          'UPDATE resource SET scope = (SELECT scope FROM resource_checkpoints) WHERE held = 0',
        );
      }
    },
  );
}
