import 'dart:io';

import 'package:skills_resources/skills_resources.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late ResourceLibrary library;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('resource-sync-library-');
    addTearDown(() => root.delete(recursive: true));
  });

  Future<void> open() async {
    library = success(await ResourceLibrary.open(root));
    addTearDown(library.close);
  }

  void seedVersionOne() {
    final db = sqlite3.open('${root.path}/resources.sqlite');
    db.execute('''
      CREATE TABLE resourceFile (sha256 TEXT NOT NULL PRIMARY KEY, size INTEGER NOT NULL,
        content_type TEXT NOT NULL, file_name TEXT NOT NULL);
      CREATE TABLE resource (
        id TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL,
        description TEXT, tags TEXT NOT NULL, value TEXT NOT NULL,
        version INTEGER NOT NULL, updated_at INTEGER NOT NULL,
        file_sha256 TEXT REFERENCES resourceFile (sha256), deleted INTEGER NOT NULL DEFAULT 0,
        synced_version INTEGER, dirty INTEGER NOT NULL DEFAULT 1
      );
      PRAGMA user_version = 1;
      INSERT INTO resource (id,kind,name,tags,value,version,updated_at)
        VALUES ('fixture','text','Existing','[]','{"text":"data"}',3,1);
    ''');
    db.close();
  }

  test('opens a populated T77 database at schema v3', () async {
    seedVersionOne();
    await open();
    await library.selectSyncAccount('account');
    expect((await library.resourceCheckpoint()).cursor, isNull);
    final row = (await library.dirtyResources()).single;
    expect(row.resource?.name, 'Existing');
    expect(row.revision, 3);
    expect(row.held, isFalse);
  });

  test(
    'v2 migration resumes known ownership and keeps unknown held rows local',
    () async {
      seedVersionOne();
      final db = sqlite3.open('${root.path}/resources.sqlite');
      db.execute('''
      ALTER TABLE resource ADD COLUMN held INTEGER NOT NULL DEFAULT 0;
      ALTER TABLE resource ADD COLUMN listed INTEGER NOT NULL DEFAULT 0;
      ALTER TABLE resource ADD COLUMN sync_issue TEXT;
      CREATE TABLE resource_checkpoints (id INTEGER NOT NULL PRIMARY KEY,
        scope TEXT NOT NULL, cursor TEXT, listing INTEGER NOT NULL,
        catching_up INTEGER NOT NULL DEFAULT 0);
      PRAGMA user_version = 2;
      INSERT INTO resource_checkpoints (id,scope,cursor,listing)
        VALUES (1,'original','saved-cursor',0);
      UPDATE resource SET synced_version=4 WHERE id='fixture';
      INSERT INTO resource (id,kind,name,tags,value,version,updated_at,held)
        VALUES ('unknown','text','Held','[]','{"text":"local"}',1,1,1);
    ''');
      db.close();

      await open();
      expect((await library.resourceCheckpoint()).cursor, 'saved-cursor');
      await library.selectSyncAccount('another');
      expect(await library.dirtyResources(), isEmpty);
      await library.selectSyncAccount('original');
      final pending = (await library.dirtyResources()).single;
      expect(pending.id, 'fixture');
      expect(pending.syncedVersion, 4);
      expect((await library.resourceSyncRow('unknown'))!.held, isTrue);
    },
  );

  test(
    'add, update and delete are dirty; a stale acknowledgement preserves edits',
    () async {
      await open();
      await library.selectSyncAccount('account');
      final added = success(
        await library.addText(name: 'A', value: const ResourceText('first')),
      );
      expect((await library.dirtyResources()).single.id, added.id);
      expect(
        await library.markResourceCreating(added.id, added.version),
        isTrue,
      );
      expect(
        (await library.resourceSyncRow(added.id))!.createAttempted,
        isTrue,
      );
      final updated = success(
        await library.update(added.id, value: const ResourceText('second')),
      );
      await library.acknowledgeResource(added.id, added.version, 1);
      var row = (await library.dirtyResources()).single;
      expect(row.syncedVersion, 1);
      expect(row.revision, updated.version);
      await library.markResourceSyncIssue(added.id, added.version, 'obsolete');
      expect((await library.resourceSyncRow(added.id))!.issue, isNull);
      await library.markResourceSyncIssue(
        added.id,
        updated.version,
        'quotaExceeded',
      );
      expect((await library.resourceSyncRow(added.id))!.issue, 'quotaExceeded');
      await library.acknowledgeResource(added.id, updated.version, 2);
      expect((await library.resourceSyncRow(added.id))!.issue, isNull);
      expect(await library.dirtyResources(), isEmpty);
      success(await library.remove(added.id));
      row = (await library.dirtyResources()).single;
      expect(row.resource, isNull);
      expect(row.syncedVersion, 2);
      await library.acknowledgeResource(added.id, row.revision, null);
      expect(await library.resourceSyncRow(added.id), isNull);
    },
  );

  test(
    'a failed conflict import rolls back both the incoming row and the copy',
    () async {
      await open();
      await library.selectSyncAccount('account');
      final local = success(
        await library.addText(
          name: 'Local',
          value: const ResourceText('local'),
        ),
      );
      final incoming = Resource(
        id: local.id,
        kind: ResourceKind.logo,
        name: 'Incoming',
        description: null,
        tags: [],
        version: 2,
        updatedAt: DateTime.utc(2026),
        value: ResourceFileValue(
          sha256: 'a' * 64,
          size: 12,
          contentType: 'image/png',
          fileName: 'logo.png',
        ),
      );
      await expectLater(
        library.applyResourceSync(
          id: local.id,
          expectedRevision: local.version,
          syncedVersion: 2,
          incoming: incoming,
          resolveConflict: true,
          copyLocal: true,
          suffix: ' (this Mac)',
        ),
        throwsException,
      );
      expect(success(await library.list()).single.name, 'Local');
      expect((await library.dirtyResources()).single.id, local.id);
      expect((await library.resourceCheckpoint()).cursor, isNull);
    },
  );
}

T success<T>(ResourceResult<T> result) => (result as ResourceSuccess<T>).value;
