import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:skills_cloud/testing.dart';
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
  late PackageSkillsWorkspaceRepository workspace;
  late StoreRepository store;
  late Directory root;
  late File active;
  const install = [
    'install',
    'https://skilldeck.cc/skills/expense-sheet-local',
    '--agent',
    'claude-code',
  ];

  Future<Map<String, dynamic>> runCli(List<String> args, {int exit = 0}) async {
    final result = await Process.run(
      cli!,
      [...args, '--no-launch', '--json'],
      environment: {'HOME': root.path, 'USERPROFILE': root.path},
      workingDirectory: root.path,
      stdoutEncoding: utf8,
    );
    expect(result.exitCode, exit);
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  }

  group('Store CLI', skip: cli == null, () {
    setUp(() async {
      root = await Directory.systemTemp.createTemp('t112-');
      addTearDown(() async {
        if (Platform.isWindows) {
          await Process.run('attrib', [
            '-R',
            p.join(root.path, '*'),
            '/S',
            '/D',
          ]);
        } else {
          await Process.run('chmod', ['-R', 'u+w', root.path]);
        }
        await root.delete(recursive: true);
      });
      final agents = await Directory(p.join(root.path, '.claude', 'skills'))
          .create(recursive: true);
      workspace = PackageSkillsWorkspaceRepository.create(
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
      final worker = FakeCloudService();
      final client = worker.client;
      await _publish(worker, root, 1);
      addTearDown(client.close);
      final origin = CloudServiceOrigin.parse('https://store.example.test');
      final api = StoreApi(
        CloudApi(
          origin: origin,
          client: client,
          sessions: InMemoryCloudSessionStore(),
        ),
      );
      store = StoreRepository(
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
        isWindows: Platform.isWindows,
        appVersion: () async => '1.1.7',
        dispatcher: dispatcher,
        executablePath: cli!,
        diagnostics: AppDiagnostics.disabled(),
      );
      addTearDown(host.stop);
      await host.start();

      final output = await runCli(install);
      expect(output['ok'], isTrue);
      expect(output['results'].single['outcome'], 'succeeded');
      final skill = workspace.current!.skills.single;
      expect(skill.source.cloudRelease?.slug, 'expense-sheet-local');
      expect(skill.source.cloudRelease?.releaseId, 'v1');
      expect(skill.activations.single.agentIds, ['claude-code']);
      active = File(p.join(agents.path, skill.slotKey, 'SKILL.md'));
      expect(await active.readAsString(), contains('Release 1'));
      expect((await store.prepareDownloads()).listSync(), isEmpty);
      await _publish(worker, root, 2);
    });

    test(
      'installs and activates v1, then App updates to v2 from the same Worker',
      () async {
        final id = workspace.current!.skills.single.id;
        final result = await store.updateFromStore(id);
        expect(result, isA<StoreWorkspaceResult<WorkspaceMutationReceipt>>());
        expect(
          (result as StoreWorkspaceResult<WorkspaceMutationReceipt>).completion,
          isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
        );
        final updated = workspace.current!.skills.single;
        expect(updated.id, id);
        expect(updated.source.cloudRelease?.releaseId, 'v2');
        expect(updated.activations.single.agentIds, ['claude-code']);
        expect(await active.readAsString(), contains('Release 2'));
        expect((await store.prepareDownloads()).listSync(), isEmpty);
      },
    );

    test('current behavior, not desired: update leaves Store Skill unchanged and reinstall fails', () async {
      final update = await runCli([
        'update',
        workspace.current!.skills.single.slotKey,
      ]);
      expect(update['ok'], isTrue);
      expect(update['error'], isNull);
      expect(update['results'].single['outcome'], 'unchanged');
      expect(update['results'].single['error'], isNull);
      final repeat = await runCli(install, exit: 1);
      expect(repeat['ok'], isFalse);
      expect(repeat['error']['code'], 'alreadyInstalled');
      expect(repeat['results'].single['outcome'], 'failed');
      expect(repeat['results'].single['error']['code'], 'alreadyInstalled');
      expect(
        workspace.current!.skills.single.source.cloudRelease?.releaseId,
        'v1',
      );
      expect(await active.readAsString(), contains('Release 1'));
    });
  });
}

// Each release has its own root commit and contains only its reachable objects.
Future<void> _publish(
  FakeCloudService worker,
  Directory root,
  int version,
) async {
  const slug = 'expense-sheet-local';
  final id = 'v$version';
  final dir = await Directory(p.join(root.path, id)).create();
  Future<String> git(List<String> args) async {
    final result = await Process.run(
      'git',
      [
        '-c',
        'core.autocrlf=false',
        '-c',
        'user.name=Fixture',
        '-c',
        'user.email=test@example.invalid',
        ...args,
      ],
      workingDirectory: dir.path,
      environment: {
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_CONFIG_GLOBAL': p.join(root.path, 'empty.config'),
      },
    );
    expect(result.exitCode, 0, reason: args.first);
    return (result.stdout as String).trim();
  }

  await git(['init', '-q']);
  final file = await File(p.join(dir.path, 'SKILL.md')).writeAsString(
    '---\nname: $slug\ndescription: Test fixture\n---\nRelease $version\n',
  );
  await git(['add', 'SKILL.md']);
  await git(['commit', '-qm', id]);
  final hash = await git(['pack-objects', '--all', 'release']);
  final bytes = await File(p.join(dir.path, 'release-$hash.pack'))
      .readAsBytes();
  final pack = {
    'sha256': sha256.convert(bytes).toString(),
    'size': bytes.length,
  };
  final date = DateTime.utc(2026, 12, version).toIso8601String();
  final release = <String, Object?>{
    'channelId': slug,
    'releaseId': id,
    'version': '1.0.$version',
    'commit': await git(['rev-parse', 'HEAD']),
    'state': 'available',
    'publishedAt': date,
    'withdrawnAt': null,
    'manifest': {
      'schema': 1,
      'name': slug,
      'tree': await git(['rev-parse', 'HEAD^{tree}']),
      'entitlement': null,
      'minAppVersion': null,
    },
    'pack': pack,
    'archive': pack,
    'files': [
      {'path': 'SKILL.md', 'size': await file.length()},
    ],
    'notes': {'en': id},
  };
  worker.storePacks[(slug, id)] = bytes;
  worker.storeReleases[(slug, id)] = release;
  worker.storeChannels[slug] = {
    'channelId': slug,
    'slug': slug,
    'version': version,
    'tier': 'free',
    'latest': release,
    'updatedAt': date,
    'listing': {
      'listed': true,
      'rank': 1,
      'category': 'design-media',
      'subcategory': 'video',
      'locales': {
        'en': {'title': slug, 'summary': slug, 'body': slug},
      },
      'media': [],
    },
  };
}
