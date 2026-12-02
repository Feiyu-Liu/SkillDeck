import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/command_host/data/command_host_dispatcher.dart';
import 'package:skills_manager/features/command_host/data/command_host_server.dart';
import 'package:skills_manager/features/command_host/data/write_command_handlers.dart';
import 'package:skills_manager/features/skills/data/repositories/package_skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_workspace/skills_workspace.dart' as backend;

import 'support/read_fixtures.dart';

void main() {
  final cli = Platform.environment['SKILLDECK_STORE_TEST_CLI'];
  test(
    'Mac CLI installs and activates a Skill through the local Worker',
    () async {
      final root = await Directory.systemTemp.createTemp('t62-');
      addTearDown(() async {
        await Process.run('chmod', ['-R', 'u+w', root.path]);
        await root.delete(recursive: true);
      });
      final agents = await Directory(p.join(root.path, '.claude', 'skills'))
          .create(recursive: true);
      final workspace = PackageSkillsWorkspaceRepository.create(
        configuration: backend.SkillsRepositoryConfiguration(
          rootPath: p.join(root.path, 'ws'),
          agentHomePath: root.path,
        ),
      );
      addTearDown(workspace.close);
      expect(
        await workspace.open(),
        isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>(),
      );
      final client = _WorkerClient();
      addTearDown(client.close);
      final origin = CloudServiceOrigin.parse('https://store.example.test');
      final api = StoreApi(
        CloudApi(
          origin: origin,
          client: client,
          sessions: InMemoryCloudSessionStore(),
        ),
      );
      final store = StoreRepository(
        api: api,
        origin: origin,
        authenticatedApi: (_) => api,
        workspace: workspace,
        appVersion: () async => '1.1.7',
        locale: () => 'en',
        accountId: () => null,
        entitlements: () => {},
        cacheDirectory: () async => root,
      );
      final dispatcher = CommandHostDispatcher(
        writeCommandHandlers(
          snapshot: () => workspace.current,
          repository: () => workspace,
          updates: testUpdates,
          agents: () async => [testAgent(id: 'claude-code')],
          members: () async => {'claude-code'},
          store: () => store,
        ),
      );
      final host = CommandHostServer(
        runDirectory: p.join(root.path, '.skilldeck', 'run'),
        isWindows: false,
        appVersion: () async => '1.1.7',
        dispatcher: dispatcher,
        executablePath: cli!,
        diagnostics: AppDiagnostics.disabled(),
      );
      addTearDown(host.stop);
      await host.start();

      final result = await Process.run(
        cli,
        [
          'install',
          'https://skilldeck.cc/skills/expense-sheet-local',
          '--agent',
          'claude-code',
          '--no-launch',
          '--json',
        ],
        environment: {'HOME': root.path},
        workingDirectory: root.path,
      );
      expect(result.exitCode, 0, reason: 'CLI store install failed');
      final output = jsonDecode(result.stdout as String) as Map;
      expect(output['ok'], isTrue);
      expect(output['results'].single['outcome'], 'succeeded');
      final skill = workspace.current!.skills.single;
      expect(skill.source.cloudRelease?.slug, 'expense-sheet-local');
      expect(skill.activations.single.agentIds, ['claude-code']);
      expect(
        File(p.join(agents.path, skill.slotKey, 'SKILL.md')).existsSync(),
        isTrue,
      );
      expect((await store.prepareDownloads()).listSync(), isEmpty);
    },
    skip: !Platform.isMacOS || cli == null,
  );
}

final class _WorkerClient extends http.BaseClient {
  final _client = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host != 'store.example.test' || request.method != 'GET') {
      throw StateError('Unexpected fixture request');
    }
    return _client.send(
      http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:8787').replace(
            path: request.url.path,
            query: request.url.hasQuery ? request.url.query : null,
          ),
        )
        ..followRedirects = false
        ..headers.addAll(request.headers),
    );
  }

  @override
  void close() => _client.close();
}
