import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/data/resource_sync_adapter.dart';
import 'package:skills_manager/features/cloud/data/resource_sync_runtime.dart';
import 'package:skills_manager/features/resources/data/resource_repository.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_resources/skills_resources.dart';

void main() {
  late FakeCloudService service;
  late Directory root;
  late _Device a, b;
  final origin = CloudServiceOrigin.parse('https://cloud.example.test');

  Future<_Device> open(String name, [String account = 'fixture']) async {
    final repo = _success(
      await ResourceRepository.open(Directory('${root.path}/$name')),
    );
    addTearDown(repo.close);
    final store = ResourceSyncAdapter(repo);
    await store.selectAccount(account);
    final sessions = InMemoryCloudSessionStore();
    final token = service.session(account, deviceName: name);
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    final api = ResourceSyncApi(
      CloudApi(client: service.client, origin: origin, sessions: sessions),
    );
    return _Device(
      repo,
      store,
      ResourceReconciler(api, store, Directory('${root.path}/$name-scratch')),
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('t80-sync-test-');
    addTearDown(() => root.delete(recursive: true));
    service = FakeCloudService();
    addTearDown(service.client.close);
    a = await open('a');
    b = await open('b');
  });

  test(
    'two devices share records, update and delete, and deduplicate files',
    () async {
      final file = await File('${root.path}/logo.png')
          .writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10, 0]);
      final first = _success(
        await a.repo.addFile(
          kind: ResourceKind.logo,
          name: 'Logo',
          file: ResourceFileInput(file),
        ),
      );
      _success(
        await a.repo.addFile(
          kind: ResourceKind.logo,
          name: 'Second',
          file: ResourceFileInput(file),
        ),
      );
      final text = await a.add('Palette', 'one');
      await a.pass();
      await b.pass();
      expect(service.resourceUploads, 1);
      expect(await b.names(), ['Logo', 'Palette', 'Second']);
      final exported = _success(await b.repo.export(first.id, root));
      expect(await File(exported).readAsBytes(), await file.readAsBytes());
      await b.edit(text.id, 'two');
      await b.pass();
      await a.pass();
      expect(await a.text(text.id), 'two');
      _success(await a.repo.remove(text.id));
      await a.pass();
      await b.pass();
      expect(await b.names(), ['Logo', 'Second']);
    },
  );

  test('equal stale writes acknowledge and divergent writes preserve both languages', () async {
    final original = await a.add('X' * 80, 'base');
    await a.pass();
    await b.pass();
    await a.edit(original.id, 'same');
    await b.edit(original.id, 'same');
    await a.pass();
    await b.pass();
    expect(await b.names(), ['X' * 80]);
    for (final suffix in [' (this device)', ' (此设备)']) {
      await a.pass();
      await a.edit(original.id, 'first $suffix');
      await b.edit(original.id, 'second $suffix');
      await a.pass();
      await b.pass(suffix: suffix);
      expect(await b.text(original.id), 'first $suffix');
      final name = '${'X' * (80 - suffix.length)}$suffix';
      expect(await b.names(), contains(name));
      await a.pass();
      expect(await a.names(), contains(name));
      final copy = _success(await a.repo.findByName(name)).single;
      expect((copy.value as ResourceText).text, 'second $suffix');
    }
  });

  test(
    'delete loses to edit, and edit against tombstone keeps the original name',
    () async {
      final original = await a.add('Snippet', 'base');
      await a.pass();
      await b.pass();
      _success(await b.repo.remove(original.id));
      await a.edit(original.id, 'first edit');
      await a.pass();
      await b.pass();
      expect(await b.text(original.id), 'first edit');
      await b.edit(original.id, 'offline edit');
      _success(await a.repo.remove(original.id));
      await a.pass();
      await b.pass();
      expect(await b.names(), ['Snippet']);
      await a.pass();
      final copy = _success(await a.repo.findByName('Snippet')).single;
      expect(copy.id, isNot(original.id));
      expect((copy.value as ResourceText).text, 'offline edit');
    },
  );

  test('a successful push acknowledges its version and leaves a concurrent edit dirty', () async {
    final original = await a.add('Snippet', 'base');
    service.beforeRequest = (request) async {
      if (request.method == 'PUT') {
        service.beforeRequest = null;
        await a.edit(original.id, 'newer');
      }
    };
    await a.pass();
    final row = (await a.store.read(original.id))!;
    expect(row.dirty, isTrue);
    expect(row.syncedVersion, 1);
    await a.pass();
    await b.pass();
    expect(await b.text(original.id), 'newer');
    expect(await b.names(), ['Snippet']);
  });

  test('a create with a lost response can still be deleted by the originating device', () async {
    final original = await a.add('Snippet', 'base');
    service.failNext(method: 'PUT', afterCommit: true);
    await a.pass(expected: ResourceSyncError.unavailable);
    await b.pass();
    expect(await b.names(), ['Snippet']);
    _success(await a.repo.remove(original.id));
    await a.pass();
    await b.pass();
    expect(await b.names(), isEmpty);
  });

  test(
    'quota and count failures are row-local and retry after space returns',
    () async {
      final file = await File('${root.path}/logo.png')
          .writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10, 0]);
      final logo = _success(
        await a.repo.addFile(
          kind: ResourceKind.logo,
          name: 'Logo',
          file: ResourceFileInput(file),
        ),
      );
      await a.add('Text', 'base');
      final extra = await a.add('Extra', 'base');
      service.resourceBytesLimit = 0;
      service.resourceCountLimit = 1;
      await a.pass();
      final issues = (await a.repo.syncLibrary.watchResourceSyncRows().first)
          .where((row) => row.issue != null)
          .toList();
      expect(
        issues.map((r) => r.issue),
        unorderedEquals(['quotaExceeded', 'storageLimitReached']),
      );
      expect(issues.every((r) => r.dirty), isTrue);
      expect(issues.map((r) => r.id), contains(logo.id));
      await b.pass();
      expect(await b.names(), hasLength(1));
      service.resourceBytesLimit = 1024;
      service.resourceCountLimit = 10;
      await a.pass();
      await b.pass();
      expect(await b.names(), ['Extra', 'Logo', 'Text']);
      expect((await a.store.read(extra.id))!.dirty, isFalse);
    },
  );

  test(
    'reset after an expired cursor drops reaped rows and keeps local edits',
    () async {
      final reaped = await a.add('Reaped', 'base');
      final edited = await a.add('Edited', 'base');
      await a.pass();
      await b.pass();
      _success(await a.repo.remove(reaped.id));
      _success(await a.repo.remove(edited.id));
      await a.pass();
      await b.edit(edited.id, 'offline');
      service.expireResourceCursors('fixture');
      await b.pass();
      expect(await b.names(), ['Edited']);
      expect(
        _success(await b.repo.findByName('Edited')).single.id,
        isNot(edited.id),
      );
    },
  );

  test('resumes a paged pull and retries a missing upload without duplicate writes', () async {
    service.resourcePageSize = 1;
    final file = await File('${root.path}/logo.png')
        .writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10, 0]);
    final logo = _success(
      await a.repo.addFile(
        kind: ResourceKind.logo,
        name: 'Logo',
        file: ResourceFileInput(file),
      ),
    );
    final text = await a.add('Text', 'base');
    service.failNext(path: '/v0/resources/${logo.id}', method: 'PUT');
    await a.pass(expected: ResourceSyncError.unavailable);
    expect(service.resourceUploads, 1);
    expect((await a.store.read(logo.id))!.dirty, isTrue);
    service.loseResourceFileOnPut = true;
    await a.pass();
    expect(service.resourceUploads, 2);
    var gets = 0;
    service.beforeRequest = (request) async {
      if (request.url.path == '/v0/resources' &&
          request.method == 'GET' &&
          ++gets == 2) {
        service.failNext(path: '/v0/resources', method: 'GET');
      }
    };
    await b.pass(expected: ResourceSyncError.unavailable);
    final checkpoint = await b.store.checkpoint();
    expect(checkpoint.cursor, isNotNull);
    expect(checkpoint.listing, isTrue);
    expect(await b.names(), hasLength(1));
    service.beforeRequest = null;
    await a.edit(text.id, 'new value during snapshot');
    await a.pass();
    await b.pass();
    expect(await b.names(), ['Logo', 'Text']);
    expect(await b.text(text.id), 'new value during snapshot');
    expect((await b.store.checkpoint()).listing, isFalse);
  });

  test('account round trip preserves pending edits and deletes and holds the other account', () async {
    final retained = await a.add('Retained', 'original');
    final edited = await a.add('Edited', 'original');
    final deleted = await a.add('Deleted', 'original');
    await a.pass();
    await b.pass();
    final sameAccount = await a.store.checkpoint();
    await a.store.selectAccount('fixture');
    expect(await a.store.checkpoint(), sameAccount);

    await a.edit(edited.id, 'offline');
    _success(await a.repo.remove(deleted.id));
    final other = await open('other', 'other-account');
    final matching = (await a.store.read(retained.id))!.record!;
    expect(
      await other.reconciler.api.put(matching, null),
      isA<ResourceSyncSuccess>(),
    );
    await a.store.selectAccount('other-account');
    expect((await a.store.checkpoint()).cursor, isNull);
    expect(await a.store.dirtyRows(), isEmpty);
    final switched = _Device(
      a.repo,
      a.store,
      ResourceReconciler(
        other.reconciler.api,
        a.store,
        a.reconciler.scratchDirectory,
      ),
    );
    final requestsBefore = service.requests.length;
    await switched.pass();
    expect(
      service.requests.skip(requestsBefore).where((r) => r.method != 'GET'),
      isEmpty,
    );
    expect(await a.names(), ['Edited', 'Retained']);
    expect(
      (await a.repo.syncLibrary.resourceSyncRow(retained.id))!.held,
      isTrue,
    );
    expect((await a.store.read(edited.id))!.syncedVersion, 1);
    expect((await a.store.read(deleted.id))!.syncedVersion, 1);
    final onlyB = await switched.add('Only B', 'private to B');
    await switched.pass();
    await switched.edit(onlyB.id, 'still private');

    await a.store.selectAccount('fixture');
    expect((await a.repo.syncLibrary.resourceSyncRow(onlyB.id))!.held, isTrue);
    expect(
      (await a.store.dirtyRows()).map((row) => row.id),
      unorderedEquals([edited.id, deleted.id]),
    );
    await a.pass();
    await b.pass();
    expect(await a.names(), ['Edited', 'Only B', 'Retained']);
    expect(await b.names(), ['Edited', 'Retained']);
    expect(await b.text(edited.id), 'offline');
    expect((await a.repo.syncLibrary.resourceSyncRow(onlyB.id))!.dirty, isTrue);
    expect((await a.repo.syncLibrary.resourceSyncRow(onlyB.id))!.held, isTrue);
  });

  test(
    'different accounts can update the same remote ID independently',
    () async {
      final original = await a.add('Shared ID', 'account A');
      await a.pass();
      final other = await open('other', 'other-account');
      expect(
        await other.reconciler.api.put(
          ResourceSyncRecord(
            id: original.id,
            version: 0,
            updatedAt: DateTime.utc(2026),
            kind: 'text',
            name: 'Shared ID',
            value: {'text': 'account B'},
          ),
          null,
        ),
        isA<ResourceSyncSuccess>(),
      );
      await a.store.selectAccount('other-account');
      final switched = _Device(
        a.repo,
        a.store,
        ResourceReconciler(
          other.reconciler.api,
          a.store,
          a.reconciler.scratchDirectory,
        ),
      );
      await switched.pass();
      final otherRow = (await a.store.readRemote(original.id))!;
      expect(otherRow.id, isNot(original.id));
      await switched.edit(otherRow.id, 'account B revised');
      await switched.pass();
      expect(await a.text(original.id), 'account A');
      await other.pass();
      expect(await other.text(original.id), 'account B revised');
      await a.store.selectAccount('fixture');
      await a.pass();
      expect(await a.names(), ['Shared ID', 'Shared ID']);
      await a.store.selectAccount('other-account');
      await switched.pass();
      expect((await a.store.readRemote(original.id))!.id, otherRow.id);
      _success(await switched.repo.remove(otherRow.id));
      await switched.pass();
      await other.pass();
      expect(await other.names(), isEmpty);
      expect(await a.text(original.id), 'account A');
    },
  );

  test(
    'runtime stops while off, debounces edits and logs only stable codes',
    () async {
      final completed = Completer<void>();
      final details = StringBuffer();
      final changes = StreamController<List<LocalResourceSyncRow>>();
      final timers = <_Timer>[];
      final runtime = ResourceSyncRuntime(
        reconciler: a.reconciler,
        diagnostics: AppDiagnostics.debug(
          writer: (line) {
            details.writeln(line);
            if (line.contains('cloud.resources.pass') &&
                !completed.isCompleted) {
              completed.complete();
            }
          },
        ),
        changes: changes.stream,
        conflictSuffix: () => ' (this device)',
        onSignInRequired: () => fail('unexpected sign-in request'),
        timer: (duration, callback) {
          expect(duration, const Duration(seconds: 5));
          final timer = _Timer(callback);
          timers.add(timer);
          return timer;
        },
      );
      addTearDown(changes.close);
      addTearDown(runtime.close);
      final resource = await a.add('secret-name', 'secret-value');
      final row = (await a.repo.syncLibrary.resourceSyncRow(resource.id))!;
      changes.add([]);
      await Future<void>.delayed(Duration.zero);
      runtime.check();
      expect(service.requests, isEmpty);
      runtime.setEnabled(true);
      await completed.future;
      changes.add([row]);
      changes.add([
        (
          id: row.id,
          remoteId: row.remoteId,
          resource: row.resource,
          revision: row.revision + 1,
          syncedVersion: row.syncedVersion,
          updatedAt: row.updatedAt,
          dirty: true,
          held: row.held,
          createAttempted: row.createAttempted,
          issue: row.issue,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(timers, hasLength(2));
      expect(timers.first.isActive, isFalse);
      runtime.setEnabled(false);
      expect(timers.last.isActive, isFalse);
      await runtime.close();
      expect(details.toString(), contains('cloud.resources.pass'));
      for (final value in ['secret-name', 'secret-value', root.path]) {
        expect(details.toString(), isNot(contains(value)));
      }
    },
  );
}

T _success<T>(ResourceResult<T> result) => (result as ResourceSuccess<T>).value;

final class _Device {
  _Device(this.repo, this.store, this.reconciler);
  final ResourceRepository repo;
  final ResourceSyncAdapter store;
  final ResourceReconciler reconciler;

  Future<Resource> add(String name, String text) async =>
      _success(await repo.addText(name: name, value: ResourceText(text)));
  Future<void> edit(String id, String text) async =>
      _success(await repo.update(id, value: ResourceText(text)));
  Future<String> text(String id) async =>
      (_success(await repo.get(id)).value as ResourceText).text;
  Future<List<String>> names() async =>
      _success(await repo.list()).map((row) => row.name).toList()..sort();
  Future<void> pass({
    String suffix = ' (this device)',
    ResourceSyncError? expected,
  }) async => expect(
    (await reconciler.reconcile(
      conflictSuffix: suffix,
      active: () => true,
    ))?.code,
    expected,
  );
}

final class _Timer implements Timer {
  _Timer(this.callback);
  final void Function() callback;
  @override
  bool isActive = true;
  @override
  int get tick => 0;
  @override
  void cancel() => isActive = false;
}
