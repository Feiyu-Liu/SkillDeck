import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:skilldeck_cli/skilldeck_cli.dart';
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/command_host/data/command_host_dispatcher.dart';
import 'package:skills_manager/features/command_host/data/command_host_server.dart';
import 'package:skills_manager/features/command_host/data/write_command_handlers.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';
import 'package:skills_manager/features/store/store_install_prompt.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

import 'support/read_fixtures.dart';
import 'support/write_repository.dart';

void main() {
  const url = 'https://skilldeck.cc/skills/expenses';
  const signedIn = 'owner';
  late FakeCloudService service;
  late WriteRepository workspace;
  late CommandHostDispatcher dispatcher;
  late List<http.Request> requests;
  late String token;
  String? account;
  late Set<String> entitlements;

  setUp(() async {
    workspace = WriteRepository();
    addTearDown(workspace.publications.close);
    service = FakeCloudService()..seedStoreListings();
    addTearDown(service.client.close);
    requests = [];
    service.beforeRequest = (request) async {
      requests.add(request);
    };
    final origin = CloudServiceOrigin.parse('https://cloud.example.test');
    final sessions = InMemoryCloudSessionStore();
    token = service.session(signedIn);
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    final api = StoreApi(
      CloudApi(origin: origin, client: service.client, sessions: sessions),
    );
    final cache = await Directory.systemTemp.createTemp('cli-store-install-');
    addTearDown(() async => cache.delete(recursive: true));
    account = null;
    entitlements = {};
    final store = StoreRepository(
      api: api,
      origin: origin,
      authenticatedApi: (_) => api,
      workspace: workspace,
      appVersion: () async => '1.1.7',
      locale: () => 'en',
      accountId: () => account,
      entitlements: () => entitlements,
      cacheDirectory: () async => cache,
    );
    dispatcher = CommandHostDispatcher(
      writeCommandHandlers(
        snapshot: () => workspace.current,
        repository: () => workspace,
        updates: testUpdates,
        agents: () async => [testAgent(id: 'claude-code')],
        members: () async => {'claude-code'},
        store: () => store,
      ),
    );
  });

  Future<CommandResult> install([Map<String, Object?> fields = const {}]) =>
      dispatcher.dispatch(
        CommandRequest(
          command: 'install',
          arguments: {'source': url, ...fields},
        ),
      );

  test(
    'both official locator forms work and malformed ones never reach Git',
    () async {
      expect(parseStoreInstallLocator(url), 'expenses');
      expect(parseStoreInstallLocator('$url/'), 'expenses');
      expect(
        parseStoreInstallLocator('https://github.com/skills/expenses'),
        isNull,
      );
      for (final source in [
        'http://skilldeck.cc/skills/expenses',
        'https://skilldeck.cc:443/skills/expenses',
        'https://skilldeck.cc:bad/skills/expenses',
        'https://abc@skilldeck.cc/skills/expenses',
        '$url?',
        '$url#',
        'https://skilldeck.cc/skills/Bad_slug',
        '$url/another',
        'https://skilldeck.cc/store/expenses',
      ]) {
        expect(
          commandExitCode(await install({'source': source})),
          2,
          reason: source,
        );
      }
      expect(
        commandExitCode(
          await install({
            'skills': ['expenses'],
          }),
        ),
        2,
      );
      expect(commandExitCode(await install({'allSkills': true})), 2);
      expect(workspace.inspectedSources, isEmpty);
      expect(requests, isEmpty);
    },
  );

  test('Free install forwards agent and project and cleans the pack', () async {
    final path = Platform.isWindows
        ? r'C:\fixture\project'
        : '/fixture/project';
    final result = await install({
      'source': '$url/',
      'agents': ['claude-code'],
      'projectPath': path,
    });
    expect(commandExitCode(result), 0);
    final request = workspace.installRequests.single;
    expect(request.agentIds, {'claude-code'});
    expect(request.storeOnly, isFalse);
    expect(request.scope, WorkspaceScope.project);
    expect(
      request.projectRootId,
      workspace.current.projectRoots
          .singleWhere((root) => root.path == path)
          .id,
    );
    expect(request.source.cloudRelease?.slug, 'expenses');
    expect(File(request.source.packPath!).existsSync(), isFalse);
    expect(workspace.inspectedSources, isEmpty);
    expect(
      requests.every(
        (request) => !request.headers.containsKey('authorization'),
      ),
      isTrue,
    );
    expect(jsonEncode(result.toOutputJson()), isNot(contains(token)));
    expect((await install()).error?.code, 'alreadyInstalled');
  });

  test('dry run reports the install without downloading or mutating', () async {
    expect(commandExitCode(await install({'dryRun': true})), 0);
    expect(workspace.installRequests, isEmpty);
    expect(
      requests.every((request) => !request.url.path.endsWith('/pack')),
      isTrue,
    );
  });

  test(
    'Pro install reports sign-in, entitlement and authorized success',
    () async {
      service.storeChannels['expenses']!['tier'] = 'pro';
      final noSession = await install();
      expect(noSession.error?.code, 'signInRequired');
      expect(
        noSession.error?.message,
        'This Skill needs SkillDeck Pro. Sign in to SkillDeck, then run the command again.',
      );
      expect(commandExitCode(noSession), 5);
      account = signedIn;
      final project = Platform.isWindows
          ? r'C:\fixture\unregistered'
          : '/fixture/unregistered';
      final noPro = await install({
        'agents': ['claude-code'],
        'projectPath': project,
      });
      expect(
        workspace.current.projectRoots.any((root) => root.path == project),
        isFalse,
      );
      expect(noPro.error?.code, 'entitlementRequired');
      expect(
        noPro.error?.message,
        'This Skill needs SkillDeck Pro. Upgrade at https://skilldeck.cc/pricing, then run the command again.',
      );
      expect(commandExitCode(noPro), 5);
      entitlements = {'pro'};
      service.setBilling(
        signedIn,
        status: 'active',
        plan: 'pro',
        entitlements: ['pro'],
      );
      final success = await install();
      expect(commandExitCode(success), 0);
      expect(
        requests
            .singleWhere((request) => request.url.path.endsWith('/pack'))
            .headers['authorization'],
        'Bearer $token',
      );
      expect(jsonEncode(success.toOutputJson()), isNot(contains(token)));
    },
  );

  test(
    'reports missing, incompatible, withdrawn and unavailable Skills',
    () async {
      final missing = await install({
        'source': 'https://skilldeck.cc/skills/missing',
      });
      final release = service.storeReleases[('expenses', 'first')]!;
      final manifest = release['manifest']! as Map<String, Object?>;
      manifest['minAppVersion'] = '9.9.9';
      final incompatible = await install();
      manifest['minAppVersion'] = null;
      release['state'] = 'withdrawn';
      final withdrawn = await install();
      release['state'] = 'available';
      service.failNext(path: '/v0/store/skills/expenses');
      final unavailable = await install();
      for (final (result, code, message, exit) in [
        (missing, 'storeSkillNotFound', 'No Store Skill has this address.', 1),
        (
          incompatible,
          'needsNewerApp',
          'This Skill needs a newer SkillDeck. Update SkillDeck, then run the command again.',
          5,
        ),
        (
          withdrawn,
          'releaseWithdrawn',
          'This Skill is no longer offered in the Store.',
          1,
        ),
        (
          unavailable,
          'storeUnavailable',
          'Could not reach the SkillDeck Store. Try again later.',
          1,
        ),
      ]) {
        expect(result.error?.code, code);
        expect(result.error?.message, message);
        expect(commandExitCode(result), exit);
        expect(jsonEncode(result.toOutputJson()), isNot(contains(token)));
      }
      expect(workspace.installRequests, isEmpty);
    },
  );

  test(
    'the Pro session stays out of CLI output and Command Host logging',
    () async {
      account = signedIn;
      entitlements = {'pro'};
      service.storeChannels['expenses']!['tier'] = 'pro';
      service.setBilling(
        signedIn,
        status: 'active',
        plan: 'pro',
        entitlements: ['pro'],
      );
      final root = await Directory.systemTemp.createTemp('t62-cli-secret-');
      addTearDown(() => root.delete(recursive: true));
      final logs = <String>[];
      final host = CommandHostServer(
        runDirectory: p.join(root.path, '.skilldeck', 'run'),
        isWindows: Platform.isWindows,
        appVersion: () async => '1.1.7',
        dispatcher: dispatcher,
        executablePath: p.join(root.path, 'SkillDeck'),
        diagnostics: AppDiagnostics.debug(writer: logs.add),
      );
      addTearDown(host.stop);
      await host.start();
      final out = StringBuffer();
      final err = StringBuffer();
      expect(
        await runSkilldeck(
          ['install', url, '--json', '--no-launch'],
          environment: {Platform.isWindows ? 'USERPROFILE' : 'HOME': root.path},
          isWindows: Platform.isWindows,
          cwd: root.path,
          out: out,
          err: err,
          interrupts: const Stream.empty(),
        ),
        0,
      );
      expect(
        requests
            .singleWhere((request) => request.url.path.endsWith('/pack'))
            .headers['authorization'],
        'Bearer $token',
      );
      expect(logs, isNotEmpty);
      expect(out.toString(), isNot(contains(token)));
      expect(err.toString(), isNot(contains(token)));
      expect(logs.join('\n'), isNot(contains(token)));
    },
  );

  test('the two prompts retain a quoted title and share the official command', () {
    const title = 'Receipts "2026"';
    const command =
        'skilldeck install https://skilldeck.cc/skills/expenses --agent <agent id>';
    final en = storeInstallPrompt(title: title, slug: 'expenses', locale: 'en');
    final zh = storeInstallPrompt(title: title, slug: 'expenses', locale: 'zh');
    expect(en, contains('Skill "Receipts "2026"" for yourself.'));
    expect(zh, contains('Skill“Receipts "2026"”'));
    for (final prompt in [en, zh]) {
      expect(prompt, contains('\n\n$command\n\n'));
      expect(prompt, contains('https://skilldeck.cc/download'));
    }
  });
}
