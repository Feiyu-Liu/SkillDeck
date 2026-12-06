import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/store/data/store_check_runtime.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';

import '../../support/fake_skills_workspace_repository.dart';

void main() {
  late Directory cache;
  late FakeSkillsWorkspaceRepository workspace;
  late FakeCloudService cloud;
  late StoreApi api;
  late StoreRepository store;
  late List<http.Request> requests;
  String? account;
  late Set<String> entitlements;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('skilldeck-store-test-');
    addTearDown(() => cache.delete(recursive: true));
    workspace = FakeSkillsWorkspaceRepository();
    addTearDown(workspace.close);
    cloud = FakeCloudService();
    addTearDown(cloud.client.close);
    requests = [];
    cloud.beforeRequest = (request) async {
      requests.add(request);
    };
    final origin = CloudServiceOrigin.parse('https://store.example.test');
    final session = InMemoryCloudSessionStore();
    await session.write(
      StoredCloudSession(origin: origin, token: cloud.session('owner')),
    );
    api = StoreApi(
      CloudApi(origin: origin, client: cloud.client, sessions: session),
    );
    account = null;
    entitlements = {};
    store = StoreRepository(
      api: api,
      origin: origin,
      authenticatedApi: (_) => api,
      workspace: workspace,
      appVersion: () async => '1.1.7',
      locale: () => 'zh',
      accountId: () => account,
      entitlements: () => entitlements,
      cacheDirectory: () async => cache,
    );
    _seed(cloud);
  });

  test(
    'Free download is anonymous and its file is removed after a takeover',
    () async {
      final previous = Directory(p.join(cache.path, 'store-downloads', 'old'));
      await previous.create(recursive: true);
      await File(p.join(previous.path, 'old.pack')).writeAsString('abandoned');
      workspace.installAttempt = WorkspaceInstallTakeoverRequired(
        FakeWorkspaceInstallTakeoverDraft(targets: []),
      );
      account = 'owner';
      final result = await store.installFromStore(
        'ch_test',
        scope: WorkspaceScope.global,
        agentIds: {'claude-code'},
      );
      expect(result, isA<StoreWorkspaceResult<WorkspaceInstallAttempt>>());
      final completion =
          (result as StoreWorkspaceResult<WorkspaceInstallAttempt>).completion;
      expect(
        (completion as WorkspaceCompleted<WorkspaceInstallAttempt>).value,
        same(workspace.installAttempt),
      );
      final install = workspace.installRequests.single;
      expect(install.agentIds, {'claude-code'});
      expect(install.source.cloudRelease?.displayLabel, '测试 Skill');
      expect(install.source.cloudRelease?.releaseId, 'rel_first');
      expect(File(install.source.packPath!).existsSync(), isFalse);
      expect(previous.existsSync(), isFalse);
      expect(
        requests.every(
          (request) => !request.headers.containsKey('authorization'),
        ),
        isTrue,
      );
    },
  );

  test(
    'Pro install requires a signed-in account and the pro entitlement',
    () async {
      cloud.storeChannels['ch_test']!['tier'] = 'pro';
      expect(
        await store.installFromStore('ch_test', scope: WorkspaceScope.global),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (v) => v.reason,
          'reason',
          StoreRefusal.signInRequired,
        ),
      );
      account = 'owner';
      expect(
        await store.installFromStore('ch_test', scope: WorkspaceScope.global),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (v) => v.reason,
          'reason',
          StoreRefusal.entitlementRequired,
        ),
      );
      expect(
        requests.any((request) => request.url.path.endsWith('/pack')),
        isFalse,
      );
      entitlements = {'pro'};
      cloud.setBilling('owner', status: 'active', entitlements: ['pro']);
      expect(
        await store.installFromStore('ch_test', scope: WorkspaceScope.global),
        isA<StoreWorkspaceResult<WorkspaceInstallAttempt>>(),
      );
      final pack = requests.singleWhere(
        (request) => request.url.path.endsWith('/pack'),
      );
      expect(pack.headers['authorization'], startsWith('Bearer '));
      expect(
        File(workspace.installRequests.single.source.packPath!).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'unknown Channel, minimum version and failed digest report typed refusals',
    () async {
      Future<StoreOperationResult<WorkspaceInstallAttempt>> install([
        String id = 'ch_test',
      ]) => store.installFromStore(id, scope: WorkspaceScope.global);
      expect(
        await install('missing'),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (v) => v.reason,
          'reason',
          StoreRefusal.notFound,
        ),
      );
      _seed(cloud, minimum: '9.0.0');
      expect(
        await install(),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (v) => v.reason,
          'reason',
          StoreRefusal.needsNewerApp,
        ),
      );
      _seed(cloud);
      cloud.storePacks[('ch_test', 'rel_first')] = [3, 2, 1];
      expect(
        await install(),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (v) => v.failure,
          'failure',
          StoreTransferFailure.digest,
        ),
      );
      expect(workspace.installRequests, isEmpty);
      expect((await store.prepareDownloads()).listSync(), isEmpty);
    },
  );

  test('an explicit Store check returns the latest observations', () async {
    _seed(cloud, second: true);
    const installed = (channelId: 'ch_test', releaseId: 'rel_first');
    final runtime = StoreCheckRuntime(
      api: api,
      origin: 'https://store.example.test',
      appVersion: () async => '1.1.7',
      stateFile: () async => File(p.join(cache.path, 'explicit_state.json')),
    );
    addTearDown(runtime.close);
    runtime.setInstalled({installed});

    final results = await runtime.checkNow();

    expect(results?[installed]?.status, StoreSkillStatus.updateAvailable);
    await runtime.close();
    expect(await runtime.checkNow(), isNull);
  });

  test('Store Check starts with an installed Skill and restores its result on restart', () async {
    _seed(cloud, second: true);
    final file = File(p.join(cache.path, 'store_state.json'));
    const installed = (channelId: 'ch_test', releaseId: 'rel_first');
    final runtime = StoreCheckRuntime(
      api: api,
      origin: 'https://store.example.test',
      appVersion: () async => '1.1.7',
      stateFile: () async => file,
    );
    addTearDown(runtime.close);
    runtime.onForeground();
    expect(requests, isEmpty);
    final found = runtime.watch().firstWhere(
      (results) => results.containsKey(installed),
    );
    runtime.setInstalled({installed});
    expect((await found)[installed]?.status, StoreSkillStatus.updateAvailable);
    expect(requests.last.url.path, '/v0/store/changes');
    await runtime.close();

    var releaseReads = 0;
    cloud.beforeRequest = (request) async {
      if (request.url.path.contains('/releases/')) releaseReads++;
    };
    final restored = StoreCheckRuntime(
      api: api,
      origin: 'https://store.example.test',
      appVersion: () async => '1.1.7',
      stateFile: () async => file,
    );
    addTearDown(restored.close);
    final persisted = restored.watch().firstWhere(
      (results) => results.containsKey(installed),
    );
    restored.setInstalled({installed});
    expect((await persisted)[installed]?.update?.releaseId, 'rel_second');
    expect(releaseReads, 0);
    final removed = restored.watch().firstWhere(
      (results) => !results.containsKey(installed),
    );
    restored.setInstalled({});
    expect(await removed, isEmpty);
  });
}

void _seed(FakeCloudService cloud, {bool second = false, String? minimum}) {
  const bytes = [1, 2, 3];
  final digest = sha256.convert(bytes).toString();
  Map<String, Object?> release(String id, String time) => {
    'channelId': 'ch_test',
    'releaseId': id,
    'version': '1.0.0',
    'commit': 'a' * 40,
    'manifest': {
      'schema': 1,
      'name': 'test-skill',
      'tree': 'b' * 40,
      'entitlement': null,
      'minAppVersion': minimum,
    },
    'state': 'available',
    'publishedAt': time,
    'withdrawnAt': null,
    'pack': {'sha256': digest, 'size': bytes.length},
    'archive': {'sha256': digest, 'size': bytes.length},
    'files': <Object?>[],
    'notes': {'en': 'Fixture'},
  };
  final first = release('rel_first', '2026-12-01T00:00:00Z');
  final latest = second ? release('rel_second', '2026-12-02T00:00:00Z') : first;
  cloud.storeChannels['ch_test'] = {
    'channelId': 'ch_test',
    'slug': 'test-skill',
    'tier': 'free',
    'version': 1,
    'updatedAt': '2026-12-02T00:00:00Z',
    'latest': latest,
    'listing': {
      'listed': true,
      'rank': 0,
      'categories': ['video'],
      'locales': {
        'en': {'title': 'Test Skill', 'summary': 'Example', 'body': ''},
        'zh': {'title': '测试 Skill', 'summary': '示例', 'body': ''},
      },
      'media': <Object?>[],
    },
  };
  cloud.storeReleases[('ch_test', 'rel_first')] = first;
  cloud.storeReleases[('ch_test', latest['releaseId'] as String)] = latest;
  cloud.storePacks[('ch_test', 'rel_first')] = bytes;
}
