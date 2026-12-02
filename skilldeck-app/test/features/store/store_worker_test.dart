import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/skills/data/repositories/package_skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/store/data/store_check_runtime.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';
import 'package:skills_workspace/skills_workspace.dart' as backend;

void main() {
  final control = Platform.environment['SKILLDECK_STORE_WORKER_CONTROL'];
  test(
    'local Worker Store install, update, withdrawal and Pro gate',
    skip: control == null,
    () async {
      final controlUri = Uri.parse(control!);
      expect(controlUri.host, '127.0.0.1');
      final root = await Directory.systemTemp.createTemp('store-worker-');
      addTearDown(() async {
        await Process.run('chmod', ['-R', 'u+w', root.path]);
        await root.delete(recursive: true);
      });
      final home = await Directory(p.join(root.path, 'home')).create();
      final workspace = PackageSkillsWorkspaceRepository.create(
        configuration: backend.SkillsRepositoryConfiguration(
          rootPath: p.join(root.path, 'workspace'),
          agentHomePath: home.path,
        ),
      );
      addTearDown(workspace.close);
      expect(
        await workspace.open(),
        isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>(),
      );

      final origin = CloudServiceOrigin.parse('https://store.example.test');
      final client = _LocalStoreClient();
      addTearDown(client.close);
      final api = StoreApi(
        CloudApi(
          origin: origin,
          client: client,
          sessions: InMemoryCloudSessionStore(),
        ),
      );
      final free = (await api.readChannelBySlug(
        Platform.environment['SKILLDECK_STORE_WORKER_FREE']!,
      ) as CloudApiSuccess<StoreChannel>).value;
      final pro = (await api.readChannelBySlug(
        Platform.environment['SKILLDECK_STORE_WORKER_PRO']!,
      ) as CloudApiSuccess<StoreChannel>).value;
      final store = StoreRepository(
        api: api,
        origin: origin,
        authenticatedApi: (_) => api,
        workspace: workspace,
        appVersion: () async => '1.1.7',
        locale: () => 'en',
        accountId: () => 'fixture-account',
        entitlements: () => {},
        cacheDirectory: () async => root,
      );
      final installed = await store.installFromStore(
        free.channelId,
        scope: WorkspaceScope.global,
      );
      expect(installed, isA<StoreWorkspaceResult<WorkspaceInstallAttempt>>());
      expect(
        (installed as StoreWorkspaceResult<WorkspaceInstallAttempt>).completion,
        isA<WorkspaceCompleted<WorkspaceInstallAttempt>>(),
      );
      final skill = workspace.current!.skills.single;

      final check = StoreCheckRuntime(
        api: api,
        origin: origin.toString(),
        appVersion: () async => '1.1.7',
        stateFile: () async => File(p.join(root.path, 'store_state.json')),
      );
      addTearDown(check.close);
      final initial = check.watch().firstWhere(
        (results) => results.values.any(
          (value) => value.status == StoreSkillStatus.upToDate,
        ),
      );
      check.setInstalled({
        (channelId: free.channelId, releaseId: free.latest!.releaseId),
      });
      await initial;

      expect((await http.post(controlUri.resolve('/advance'))).statusCode, 200);
      final found = check.watch().firstWhere(
        (results) => results.values.any(
          (value) => value.status == StoreSkillStatus.updateAvailable,
        ),
      );
      check.onForeground();
      final offer = (await found).values.single.update!;
      final updated = await store.updateFromStore(skill.id);
      expect(
        (updated as StoreWorkspaceResult<WorkspaceMutationReceipt>).completion,
        isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
      );
      expect(
        workspace.current!.skills.single.source.cloudRelease?.releaseId,
        offer.releaseId,
      );

      final settled = check.watch().firstWhere(
        (results) => results.values.any(
          (value) =>
              value.status == StoreSkillStatus.upToDate &&
              results.keys.single.releaseId == offer.releaseId,
        ),
      );
      check.setInstalled({
        (channelId: free.channelId, releaseId: offer.releaseId),
      });
      await settled;
      expect(
        (await http.post(controlUri.resolve('/withdraw'))).statusCode,
        200,
      );
      final withdrawn = check.watch().firstWhere(
        (results) => results.values.any(
          (value) => value.status == StoreSkillStatus.installedReleaseWithdrawn,
        ),
      );
      check.onForeground();
      await withdrawn;
      expect(workspace.current!.skills.single.id, skill.id);
      expect(
        await store.installFromStore(
          pro.channelId,
          scope: WorkspaceScope.global,
        ),
        isA<StoreRefused<WorkspaceInstallAttempt>>().having(
          (result) => result.reason,
          'reason',
          StoreRefusal.entitlementRequired,
        ),
      );
    },
  );
}

/// The application sees its HTTPS origin while the isolated dev Worker
/// receives requests on its fixed loopback address.
final class _LocalStoreClient extends http.BaseClient {
  final _client = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host != 'store.example.test' || request.method != 'GET') {
      throw StateError('Unexpected local test request');
    }
    final local = Uri.parse('http://127.0.0.1:8787').replace(
      path: request.url.path,
      query: request.url.hasQuery ? request.url.query : null,
    );
    return _client.send(
      http.Request('GET', local)
        ..followRedirects = false
        ..headers.addAll(request.headers),
    );
  }

  @override
  void close() => _client.close();
}
