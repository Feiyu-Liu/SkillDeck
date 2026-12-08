import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/data/file_sync_state_store.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

final _origin = CloudServiceOrigin.parse('https://cloud.example.test');

void main() {
  test(
    'received changes in a feed pass share one dismissible summary',
    () async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final runtime = await _runtime(
        service,
        session: service.session('owner'),
      );
      service.beforeRequest = (request) async {
        if (request.url.path == '/v0/feed') {
          runtime.onReceived('first');
          runtime.onReceived('second');
        }
      };
      runtime.onReceived('outside-feed');
      expect((await runtime.watch().first).received, isEmpty);
      final applied = runtime.watch().firstWhere(
        (state) => state.received.length == 2,
      );
      runtime.start();
      expect((await applied.timeout(const Duration(seconds: 5))).received, {
        'first': 1,
        'second': 1,
      });
      runtime.dismissReceived();
      expect((await runtime.watch().first).received, isEmpty);
    },
  );

  test(
    'turn-off failure keeps the local link, cursor and running account',
    () async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final client = MockClient((request) async {
        expect(request.url.path, '/v0/sync/off');
        expect(jsonDecode(request.body), {'epoch': 3});
        return http.Response('{}', 503);
      });
      addTearDown(client.close);
      final state = InMemorySyncStateStore();
      await state.put(
        const SyncLink(managedSkillId: 'local', lineageId: 'lineage'),
      );
      await state.setFeedCursor('unchanged');
      final runtime = await _runtime(
        service,
        session: service.session('owner'),
        state: state,
        client: client,
      );
      await runtime.runAction((sync) async {
        sync.api.syncEpoch = 3;
      });
      expect(await runtime.disable(), isFalse);
      expect(runtime.masterEnabled, isTrue);
      expect((await state.links()).single.managedSkillId, 'local');
      expect(await state.feedCursor(), 'unchanged');
    },
  );

  for (final remoteState in ['off', 'on']) {
    test(
      'turn-off at a stale epoch clears local sync once (remote $remoteState)',
      () async {
        final service = FakeCloudService();
        addTearDown(service.client.close);
        final client = MockClient((request) async {
          expect(request.url.path, '/v0/sync/off');
          return http.Response(
            jsonEncode({
              'error': 'syncEpochChanged',
              'state': remoteState,
              'epoch': 5,
            }),
            409,
          );
        });
        addTearDown(client.close);
        final state = InMemorySyncStateStore();
        await state.put(
          const SyncLink(managedSkillId: 'local', lineageId: 'old'),
        );
        await state.setFeedCursor('old');
        final purges = <bool>[];
        late final CloudSyncRuntime runtime;
        runtime = await _runtime(
          service,
          session: service.session('owner'),
          client: client,
          state: state,
          onEpochChanged: () => runtime.remoteEpochChanged(),
          purge: (remote) async {
            purges.add(remote);
            await state.unlink('local');
            await state.setFeedCursor(null);
          },
        );
        await runtime.runAction((sync) async {
          sync.api.syncEpoch = 3;
        });
        expect(await runtime.disable(), isTrue);
        expect(runtime.masterEnabled, isFalse);
        expect(purges, [true]);
        expect(await state.links(), isEmpty);
        expect(await state.feedCursor(), isNull);
        expect((await runtime.watch().first).notice, CloudSyncNotice.remoteOff);
      },
    );
  }

  test(
    'enable waits for an in-flight feed check before handling the request',
    () async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final entered = Completer<void>(), release = Completer<void>();
      service.beforeRequest = (request) async {
        if (request.url.path == '/v0/feed') {
          entered.complete();
          await release.future;
        }
      };
      final runtime = await _runtime(
        service,
        session: service.session('owner'),
      );
      runtime.start();
      await entered.future.timeout(const Duration(seconds: 5));
      var finished = false;
      final duplicate = runtime
          .enable(1, true, [])
          .whenComplete(() => finished = true);
      try {
        await Future<void>.delayed(Duration.zero);
        expect(finished, isFalse);
      } finally {
        release.complete();
      }
      expect(await duplicate, isFalse);
    },
  );

  test('enable returns before the initial uploads finish', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final local = FakeSyncWorkspace();
    final skill = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/skill'),
      name: 'skill',
    );
    final release = Completer<void>();
    service.beforeRequest = (request) async {
      if (request.url.path.endsWith('/head')) await release.future;
    };
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: local,
      masterEnabled: false,
    );
    expect(
      await runtime
          .enable(1, true, [skill.id])
          .timeout(const Duration(seconds: 5)),
      isTrue,
    );
    var uploaded = false;
    unawaited(runtime.initialUploads.whenComplete(() => uploaded = true));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(uploaded, isFalse);
    release.complete();
    await runtime.initialUploads.timeout(const Duration(seconds: 10));
    expect(service.requests.any((r) => r.path.endsWith('/head')), isTrue);
  });

  test('enable saves the initial uploads until each one starts', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final local = FakeSyncWorkspace();
    final first = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/first'),
      name: 'first',
    );
    final second = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/second'),
      name: 'second',
    );
    final release = Completer<void>();
    service.beforeRequest = (request) async {
      if (request.url.path.endsWith('/head')) await release.future;
    };
    final saved = <Set<String>>[];
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: local,
      masterEnabled: false,
      savePendingUploads: (ids) async => saved.add(ids),
    );
    expect(await runtime.enable(1, true, [first.id, second.id]), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(saved.first, {first.id, second.id});
    release.complete();
    await runtime.initialUploads.timeout(const Duration(seconds: 10));
    await Future<void>.delayed(Duration.zero);
    expect(saved.last, isEmpty);
  });

  test('batch uploads count across Skills without dropping progress', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final local = FakeSyncWorkspace();
    final first = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/first'),
      name: 'first',
    );
    final second = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/second'),
      name: 'second',
    );
    late final CloudSyncRuntime runtime;
    service.beforeRequest = (request) async {
      // Stands in for the API's upload progress callback.
      if (request.method == 'PUT') {
        runtime.transfer(request.url.pathSegments[2], true);
      }
    };
    runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: local,
      masterEnabled: false,
    );
    final seen = <({String name, bool upload, int current, int total})?>[];
    final startingAtSecond = <Set<String>>[];
    final subscription = runtime.watch().listen((state) {
      seen.add(state.transfer);
      if (state.transfer?.current == 2) startingAtSecond.add(state.starting);
    });
    addTearDown(subscription.cancel);
    expect(await runtime.enable(1, true, [first.id, second.id]), isTrue);
    await runtime.initialUploads.timeout(const Duration(seconds: 10));
    await Future<void>.delayed(Duration.zero);
    final firstShown = seen.indexWhere((transfer) => transfer != null);
    final during = seen.sublist(firstShown, seen.length - 1);
    expect(during, everyElement(isNotNull));
    expect(
      {for (final transfer in during) (transfer!.current, transfer.total)},
      {(1, 2), (2, 2)},
    );
    expect(seen.last, isNull);
    // The first Skill is released once its own upload settles.
    expect(startingAtSecond, isNotEmpty);
    expect(startingAtSecond, everyElement(isNot(contains(first.id))));
  });

  test('downloads count against the planned total', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: FakeSyncWorkspace(),
      masterEnabled: false,
    );
    Future<(int, int)?> shown() async {
      final transfer = (await runtime.watch().first).transfer;
      return transfer == null ? null : (transfer.current, transfer.total);
    }

    runtime.planDownloads(3);
    runtime.transfer('one', false);
    expect(await shown(), (1, 3));
    runtime.transfer('two', false);
    expect(await shown(), (2, 3));
    runtime.transfer('three', false);
    runtime.transfer('four', false);
    // More downloads than planned never show a count above the total.
    expect(await shown(), (4, 4));
  });

  test('a restarted runtime resumes saved uploads after bootstrap', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final local = FakeSyncWorkspace();
    final skill = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/skill'),
      name: 'skill',
    );
    final saved = <Set<String>>[];
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: local,
      pendingUploads: {skill.id, 'deleted-skill'},
      savePendingUploads: (ids) async => saved.add(ids),
    );
    final linked = runtime.watch().firstWhere(
      (state) => state.links[skill.id]?.lineageId != null,
    );
    runtime.start();
    await linked.timeout(const Duration(seconds: 10));
    await runtime.initialUploads.timeout(const Duration(seconds: 10));
    await Future<void>.delayed(Duration.zero);
    expect(saved.last, isEmpty);
  });

  test('turning sync off elsewhere drops the saved uploads', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final local = FakeSyncWorkspace();
    final skill = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/skill'),
      name: 'skill',
    );
    final release = Completer<void>();
    service.beforeRequest = (request) async {
      if (request.url.path.endsWith('/head')) await release.future;
    };
    final saved = <Set<String>>[];
    var purged = false;
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      workspace: local,
      masterEnabled: false,
      purge: (_) async => purged = true,
      savePendingUploads: (ids) async => saved.add(ids),
    );
    expect(await runtime.enable(1, true, [skill.id]), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final writes = saved.length;
    runtime.remoteEpochChanged();
    release.complete();
    await runtime.initialUploads.timeout(const Duration(seconds: 10));
    await runtime.close();
    expect(purged, isTrue);
    expect(saved.length, writes);
  });

  test(
    'disabled notes and tags skip metadata traffic while content synchronizes',
    () async {
      final service = FakeCloudService(supportsMetadata: true);
      addTearDown(service.client.close);
      final local = FakeSyncWorkspace();
      final skill = local.seed(
        source: PortableSource.git(locator: 'https://example.invalid/skill'),
        name: 'skill',
      );
      final runtime = await _runtime(
        service,
        session: service.session('owner'),
        workspace: local,
      );
      await runtime.setNotes(false);
      await runtime.runAction((sync) => sync.startSyncing(skill.id));
      expect(
        service.requests.any(
          (r) => r.path.contains('metadata') || r.path.startsWith('/v0/tags'),
        ),
        isFalse,
      );
      expect(service.requests.any((r) => r.path.endsWith('/head')), isTrue);
      await runtime.setNotes(true);
      expect(runtime.notesEnabled, isTrue);
    },
  );

  test('occupant status follows the same remote identity as its actions', () {
    CloudSyncState state({
      Set<String> exclusions = const {},
      Set<String> applying = const {},
      String? ownLineage,
    }) => CloudSyncState(
      links: {
        if (ownLineage != null)
          'local': SyncLink(managedSkillId: 'local', lineageId: ownLineage),
      },
      outcomes: {
        'remote': const SyncNeedsAttention(
          AttentionReason.slotOccupied,
          occupant: 'local',
        ),
      },
      exclusions: exclusions,
      applying: applying,
    );
    expect(
      state().skill('local').attention?.reason,
      AttentionReason.slotOccupied,
    );
    expect(state().occupiedLineage('local'), 'remote');
    expect(state().skill('unrelated').attention, isNull);
    expect(state(exclusions: {'remote'}).skill('local').attention, isNull);
    expect(state(ownLineage: 'remote').skill('local').attention, isNull);
    expect(
      state(applying: {'local'}).skill('local').status,
      CloudSkillSyncStatus.applying,
    );
  });

  for (final serviceReachable in [false, true]) {
    test(
      'a sync-session expiry is final when the session route is ${serviceReachable ? 'reachable' : 'offline'}',
      () async {
        final store = InMemoryCloudSessionStore();
        await store.write(_session('owner', 'expired'));
        var reads = 0;
        final client = MockClient((request) async {
          expect(request.url.path, '/api/auth/get-session');
          if (++reads > 1 && !serviceReachable) {
            throw http.ClientException('fixture endpoint offline');
          }
          return http.Response(
            jsonEncode({
              'user': {'id': 'owner', 'email': 'owner@example.test'},
              'session': {'expiresAt': '2036-01-01T00:00:00Z'},
            }),
            200,
          );
        });
        addTearDown(client.close);
        final container = ProviderContainer.test(
          overrides: [
            cloudOriginProvider.overrideWithValue(_origin),
            cloudSessionStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWithValue(client),
          ],
        );
        final initial = await container.read(
          cloudSignInViewModelProvider.future,
        );
        expect(initial.verifiedAccount?.id, 'owner');
        await container
            .read(cloudSignInViewModelProvider.notifier)
            .sessionExpired('owner');
        expect(
          container.read(cloudSignInViewModelProvider).value?.phase,
          CloudSignInPhase.signedOut,
        );
        expect(await store.read(_origin), isNull);
        expect(reads, 1);
      },
    );
  }

  test(
    'late 401 on the signed-out account cannot erase the new session',
    () async {
      final store = InMemoryCloudSessionStore();
      final container = ProviderContainer.test(
        overrides: [cloudSessionStoreProvider.overrideWithValue(store)],
      );
      await store.write(_session('old', 'old-token'));
      final requested = Completer<void>(), released = Completer<void>();
      final client = MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer old-token');
        requested.complete();
        await released.future;
        return http.Response('{}', 401);
      });
      addTearDown(client.close);
      final reader = container.read(cloudAccountSessionStoreProvider('old'));
      final api = CloudApi(client: client, origin: _origin, sessions: reader);
      final pending = api.checkFeed();
      await requested.future;
      await store.write(_session('new', 'new-token'));
      released.complete();
      expect(await pending, isA<ApiSignInRequired>());
      expect(await reader.read(_origin), isNull);
      expect((await store.read(_origin))?.account?.id, 'new');
      expect(
        (await container
                .read(cloudAccountSessionStoreProvider('new'))
                .read(_origin))
            ?.token,
        'new-token',
      );
    },
  );

  test(
    'on an expired session a runtime stops and a fresh runtime can start',
    () async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final expired = Completer<void>();
      final old = await _runtime(
        service,
        session: 'expired',
        onSignInRequired: expired.complete,
      );
      old.start();
      await expired.future;
      await old.close();
      final requests = service.requests.length;
      old.onReconnect();
      await expectLater(old.runAction((_) async => true), throwsStateError);
      expect(service.requests, hasLength(requests));

      final next = await _runtime(service, session: service.session('new'));
      final boot = next.watch().firstWhere((state) => state.bootstrapCompleted);
      next.start();
      expect((await boot).notice, isNull);
      expect(service.requests.where((r) => r.path == '/v0/feed'), hasLength(1));
    },
  );

  test('coalesces lifecycle checks behind the running check and stops on a protocol defect', () async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final firstFeed = Completer<void>(), release = Completer<void>();
    var feeds = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v0/feed') {
        if (++feeds == 1) {
          firstFeed.complete();
          await release.future;
        } else {
          return http.Response('malformed', 200);
        }
      }
      return http.Response.fromStream(
        await service.client.send(
          http.Request(request.method, request.url)
            ..headers.addAll(request.headers),
        ),
      );
    });
    addTearDown(client.close);
    final logs = <String>[];
    final runtime = await _runtime(
      service,
      session: service.session('owner'),
      client: client,
      diagnostics: AppDiagnostics.debug(writer: logs.add),
    );
    final stopped = runtime.watch().firstWhere(
      (state) => state.notice == CloudSyncNotice.stopped,
    );
    runtime.start();
    await firstFeed.future;
    runtime.onForeground();
    runtime.onWake();
    runtime.onReconnect();
    expect(feeds, 1);
    release.complete();
    await stopped;
    expect(feeds, 2);
    runtime.onForeground();
    await expectLater(runtime.runAction((_) async => true), throwsStateError);
    expect(feeds, 2);
    expect(logs.single, contains('cloud_protocol'));
    expect(logs.single, isNot(contains('malformed')));
  });

  test(
    'an automatic check stops safely when local sync state cannot be written',
    () async {
      final support = await Directory.systemTemp.createTemp(
        'unwritable-sync-state-',
      );
      addTearDown(() => support.delete(recursive: true));
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final state = FileSyncStateStore(
        supportDirectory: support.path,
        origin: _origin,
        accountId: 'account',
        deviceId: 'device',
        onDiagnostic: (code) =>
            fail('Unexpected state quarantine: ${code.name}'),
      );
      final logs = <String>[];
      final runtime = await _runtime(
        service,
        session: service.session('account'),
        state: state,
        diagnostics: AppDiagnostics.debug(writer: logs.add),
      );
      final boot = runtime.watch().firstWhere(
        (state) => state.bootstrapCompleted,
      );
      runtime.start();
      await boot;
      final checkpoint = support
          .listSync(recursive: true)
          .whereType<File>()
          .single;
      final prior = await checkpoint.readAsString();
      final preserved = await checkpoint.parent.rename(
        '${checkpoint.parent.path}-saved',
      );
      await File(checkpoint.parent.path)
          .writeAsString('Blocks the next directory create.');

      final stopped = runtime.watch().firstWhere(
        (state) => state.notice == CloudSyncNotice.stopped,
      );
      runtime.onForeground();
      await stopped;
      final requests = service.requests.length;
      runtime.onForeground();
      runtime.onReconnect();
      runtime.onWake();
      runtime.onWorkspaceCommitted();
      await expectLater(
        runtime.runAction(
          (_) async => fail('Stopped sync ran a queued action'),
        ),
        throwsStateError,
      );
      expect(service.requests, hasLength(requests));
      expect(logs.single, contains('local_state_io'));
      expect(logs.single, isNot(contains(support.path)));
      expect(
        await File(p.join(preserved.path, p.basename(checkpoint.path)))
            .readAsString(),
        prior,
      );
    },
  );

  test('a persisted quota block is displayed as waiting', () {
    const state = CloudSyncState(
      links: {
        'skill': SyncLink(
          managedSkillId: 'skill',
          lineageId: 'lineage',
          uploadBlockedByQuota: true,
        ),
      },
    );
    expect(state.skill('skill').status, CloudSkillSyncStatus.waiting);
  });

  test(
    'only explicit account sign-in rebaselines existing local tags',
    () async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final client = MockClient((request) async {
        if (request.url.path == '/v0/tags') return http.Response('{}', 404);
        return http.Response.fromStream(
          await service.client.send(
            http.Request(request.method, request.url)
              ..headers.addAll(request.headers),
          ),
        );
      });
      addTearDown(client.close);
      final workspace = FakeSyncWorkspace();
      final prior = workspace.createLocalTag('Prior account');
      final pending = workspace.createLocalTag('Pending for this account');
      final stored = SyncMetadataState(
        knownTagIds: {pending.id, 'deleted-tag'},
        eligibleTagIds: {pending.id, 'deleted-tag'},
      );
      for (final explicit in [false, true]) {
        final state = InMemorySyncStateStore();
        await state.setMetadataState(stored);
        final runtime = await _runtime(
          service,
          session: service.session('test-account'),
          client: client,
          state: state,
          workspace: workspace,
          rebaselineTagsOnStart: explicit,
        );
        final checked = runtime.watch().firstWhere(
          (state) => state.metadataUnavailable,
        );
        runtime.start();
        expect((await checked).bootstrapCompleted, isTrue);
        final tags = await state.metadataState();
        expect(
          tags.knownTagIds,
          explicit ? {prior.id, pending.id} : stored.knownTagIds,
        );
        expect(
          tags.eligibleTagIds,
          explicit ? {pending.id} : stored.eligibleTagIds,
        );
        await runtime.close();
      }
    },
  );

  for (final status in [429, 503]) {
    test(
      'automatic checks honor metadata Retry-After on HTTP $status',
      () async {
        final service = FakeCloudService(supportsMetadata: true);
        addTearDown(service.client.close);
        final workspace = FakeSyncWorkspace();
        final state = InMemorySyncStateStore();
        final sessions = InMemoryCloudSessionStore();
        await sessions.write(_session('account', service.session('account')));
        var elapsed = Duration.zero;
        final timers = <Duration, _TestTimer>{};
        final runtime = CloudSyncRuntime(
          accountId: 'account',
          reconciler: Reconciler(
            api: CloudApi(
              client: service.client,
              origin: _origin,
              sessions: sessions,
            ),
            workspace: workspace,
            state: state,
            scratchDirectory: '',
          ),
          diagnostics: AppDiagnostics.disabled(),
          onSignInRequired: () => fail('Unexpected authorization failure'),
          elapsed: () => elapsed,
          createTimer: (delay, run) => timers[delay] = _TestTimer(run),
        );
        addTearDown(runtime.close);
        Future<void> check(void Function() trigger) async {
          final next = runtime.watch().skip(1).first;
          trigger();
          await next;
          // The scheduler starts its next timer after the runtime publishes.
          await Future<void>.delayed(Duration.zero);
        }

        int attempts() => service.requests
            .where((r) => r.path == '/v0/tags' && r.method == 'POST')
            .length;
        int feeds() =>
            service.requests.where((r) => r.path == '/v0/feed').length;

        await check(runtime.start);
        final initial = await runtime.watch().first;
        expect(initial.lastFeedCheck, isNotNull);
        final before = await state.workspaceCursor();
        expect(feeds(), 1);
        expect(before, isNotNull);
        workspace.createLocalTag('Retry this tag');
        service.failNext(
          path: '/v0/tags',
          method: 'POST',
          status: status,
          retryAfter: const Duration(minutes: 3),
        );
        await check(runtime.syncNow);
        expect(attempts(), 1);
        expect(feeds(), 1);
        expect(await state.workspaceCursor(), before);

        final failed = await runtime.watch().first;
        expect(failed.lastFeedCheck, initial.lastFeedCheck);
        expect(failed.retryPending, isTrue);
        runtime.syncNow();
        await Future<void>.delayed(Duration.zero);
        expect(attempts(), 1);
        runtime.onWorkspaceCommitted();
        elapsed = const Duration(seconds: 2);
        await check(timers[elapsed]!.fire);
        expect(attempts(), 1);
        elapsed = const Duration(seconds: 179);
        await check(runtime.onWake);
        expect(attempts(), 1);
        expect(feeds(), 1);

        elapsed = const Duration(minutes: 3);
        await check(timers[const Duration(seconds: 1)]!.fire);
        expect(attempts(), 2);
        expect(await state.workspaceCursor(), isNot(before));
      },
    );
  }

  test(
    'manual Note resolution waits for the recovery read Retry-After',
    () async {
      final service = FakeCloudService(supportsMetadata: true);
      addTearDown(service.client.close);
      final workspace = FakeSyncWorkspace();
      final skill = workspace.seed(
        source: PortableSource.git(
          locator: 'https://github.com/test/skill.git',
        ),
      );
      var elapsed = Duration.zero;
      final runtime = await _runtime(
        service,
        session: service.session('account'),
        workspace: workspace,
        elapsed: () => elapsed,
      );
      final setup = await runtime.runAction((sync) async {
        await sync.bootstrap();
        await sync.startSyncing(skill.id);
        final id = (await sync.state.links()).single.lineageId!;
        await sync.api.writeNote(id, expectedVersion: 0, value: 'First');
        await sync.api.openNoteConflict(
          id,
          expectedVersion: 1,
          value: 'Second',
        );
        await sync.feedCheck();
        return (id: id, attention: sync.metadataAttention[skill.id]!);
      });
      final path = '/v0/lineages/${setup.id}/metadata/note';
      const retryAfter = Duration(seconds: 54);
      service.failNext(path: '$path/resolve', status: 503);
      service.failNext(path: path, status: 429, retryAfter: retryAfter);
      expect(
        await runtime.resolveNoteConflict(
          skill.id,
          expectedVersion: setup.attention.note!.version,
          expectedLocalNote: setup.attention.localNote,
          value: 'Local choice',
        ),
        isA<WaitingToUpload>().having(
          (result) => result.retryAfter,
          'retryAfter',
          retryAfter,
        ),
      );
      final requests = service.requests.length;
      Future<SyncOutcome> retry() => runtime.resolveNoteConflict(
        skill.id,
        expectedVersion: setup.attention.note!.version,
        expectedLocalNote: 'Local choice',
        value: 'Local choice',
      );
      elapsed = const Duration(seconds: 53);
      expect(await retry(), isA<WaitingToUpload>());
      expect(service.requests, hasLength(requests));
      elapsed = retryAfter;
      expect(await retry(), isA<SkillSynced>());
    },
  );
}

final class _TestTimer extends Fake implements Timer {
  _TestTimer(this._run);
  final void Function() _run;
  @override
  bool isActive = true;
  @override
  void cancel() => isActive = false;
  void fire() {
    expect(isActive, isTrue);
    cancel();
    _run();
  }
}

StoredCloudSession _session(String accountId, String token) =>
    StoredCloudSession(
      origin: _origin,
      token: token,
      account: CloudAccount(
        id: accountId,
        email: '$accountId@example.test',
        sessionExpiresAt: DateTime.utc(2027),
      ),
    );

Future<CloudSyncRuntime> _runtime(
  FakeCloudService service, {
  required String session,
  http.Client? client,
  void Function()? onEpochChanged,
  Future<void> Function(bool)? purge,
  void Function()? onSignInRequired,
  AppDiagnostics? diagnostics,
  FakeSyncWorkspace? workspace,
  SyncStateStore? state,
  Duration Function()? elapsed,
  bool rebaselineTagsOnStart = false,
  bool masterEnabled = true,
  Set<String> pendingUploads = const {},
  Future<void> Function(Set<String>)? savePendingUploads,
}) async {
  final directory = await Directory.systemTemp.createTemp('sync-runtime-');
  addTearDown(() => directory.delete(recursive: true));
  final sessions = InMemoryCloudSessionStore();
  await sessions.write(_session('account', session));
  final runtime = CloudSyncRuntime(
    accountId: 'account',
    reconciler: Reconciler(
      api: CloudApi(
        client: client ?? service.client,
        onEpochChanged: onEpochChanged,
        origin: _origin,
        sessions: sessions,
      ),
      workspace: workspace ?? FakeSyncWorkspace(),
      state: state ?? InMemorySyncStateStore(),
      scratchDirectory: directory.path,
    ),
    purge: purge,
    diagnostics: diagnostics ?? AppDiagnostics.disabled(),
    elapsed: elapsed,
    rebaselineTagsOnStart: rebaselineTagsOnStart,
    masterEnabled: masterEnabled,
    pendingUploads: pendingUploads,
    savePendingUploads: savePendingUploads,
    onSignInRequired:
        onSignInRequired ?? () => fail('Sign-in required unexpectedly'),
  );
  addTearDown(runtime.close);
  return runtime;
}
