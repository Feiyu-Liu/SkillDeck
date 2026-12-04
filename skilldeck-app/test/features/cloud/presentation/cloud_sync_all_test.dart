import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/features/settings/presentation/widgets/settings_layout.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_cloud/skills_cloud.dart' as cloud;
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/skills/device_agents_providers.dart';
import 'package:skills_manager/features/skills/models/installed_skill.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/presentation/view_models/skill_browser_view_model.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/fake_skills_workspace_repository.dart';
import '../../../support/skills_manager_test_app.dart';

final _origin = cloud.CloudServiceOrigin.parse('https://cloud.example.test');
final _toggle = find.byKey(const Key('cloud-sync-all'));

void main() {
  final preferences = SharedPreferencesAsyncPlatform.instance;
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  tearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);

  testWidgets('confirm uploads only Device Only Skills and watches additions', (
    tester,
  ) async {
    final fixture = _Fixture();
    final first = fixture.add('first');
    final linked = fixture.add('linked');
    await fixture.links.put(
      cloud.SyncLink(managedSkillId: linked.id.value, lineageId: 'remote'),
    );
    await fixture.runtime.runAction((_) async {});
    await fixture.signIn('owner');
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(find.text('Sync 1 Skill?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cloud-sync-all-cancel')));
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoSwitch>(_toggle).value, isFalse);
    expect(fixture.creates, 0);

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-sync-all-confirm')));
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoSwitch>(_toggle).value, isTrue);
    expect(fixture.creates, 1);
    expect(
      (await fixture.links.links()).map((link) => link.managedSkillId),
      unorderedEquals([first.id.value, linked.id.value]),
    );

    await fixture.runtime.runAction((sync) => sync.stopSyncing(first.id.value));
    fixture.add('already-from-cloud', linked: true);
    fixture.add('new');
    await tester.pumpAndSettle();
    expect(fixture.creates, 2);
    expect(
      (await fixture.links.links()).map((link) => link.managedSkillId),
      unorderedEquals(['skill-1', 'skill-2', 'skill-3']),
    );

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoSwitch>(_toggle).value, isFalse);
    fixture.add('after-off');
    await tester.pumpAndSettle();
    expect(fixture.creates, 2);
    expect((await fixture.links.links()), hasLength(3));

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(find.text('Sync 2 Skills?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cloud-sync-all-cancel')));
    await tester.pumpAndSettle();
    await fixture.close(tester);
  });

  test('queued Skills show waiting before their uploads start', () async {
    final fixture = _Fixture();
    final first = fixture.add('first');
    final second = fixture.add('second');
    final release = Completer<void>();
    final started = Completer<void>();
    fixture.beforeCreate = () {
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    await fixture.signIn('owner');
    final batch = fixture.runtime.startDeviceOnlySkills([
      first.id.value,
      second.id.value,
    ]);
    await started.future;
    expect(fixture.creates, 1);
    expect(
      (await fixture.runtime.watch().first).skill(second.id.value).status,
      CloudSkillSyncStatus.waiting,
    );
    release.complete();
    await batch;
    expect(fixture.creates, 2);
    await fixture.runtime.close();
    fixture.client.close();
  });

  test(
    'batch returns the failed start and continues with later Skills',
    () async {
      final fixture = _Fixture();
      final first = fixture.add('first');
      final failed = fixture.add('failed');
      final last = fixture.add('last');
      await fixture.signIn('owner');
      fixture.beforeCreate = () async {
        if (fixture.creates == 2) {
          await fixture.links.unlink(failed.id.value);
          throw UnsupportedError('Synthetic start failure');
        }
      };

      final unstarted = await fixture.runtime.startDeviceOnlySkills([
        first.id.value,
        failed.id.value,
        last.id.value,
      ]);

      expect(unstarted, {failed.id.value});
      expect(fixture.creates, 3);
      final sync = await fixture.runtime.watch().first;
      expect(sync.starting, isEmpty);
      expect(sync.links.keys, unorderedEquals([first.id.value, last.id.value]));
      await fixture.runtime.close();
      fixture.client.close();
    },
  );

  testWidgets('confirmed Skills retry after the stopped runtime is replaced', (
    tester,
  ) async {
    final fixture = _Fixture();
    final failed = fixture.add('failed');
    final skipped = fixture.add('skipped');
    final stopped = fixture.runtime;
    await fixture.signIn('owner');
    fixture.beforeCreate = () async {
      await fixture.links.unlink(failed.id.value);
      throw StateError('local_state_io');
    };

    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-sync-all-confirm')));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(_toggle));
    expect(
      container.read(cloudSyncStateProvider).value?.notice,
      CloudSyncNotice.stopped,
    );
    expect(fixture.creates, 1);
    expect(await fixture.links.links(), isEmpty);

    final added = fixture.add('added-while-stopped');
    await tester.pumpAndSettle();
    expect(fixture.creates, 1);
    fixture.beforeCreate = null;
    fixture.runtime = fixture.newRuntime();
    container.invalidate(cloudSyncRuntimeProvider);
    await tester.pumpAndSettle();

    expect(fixture.creates, 4);
    expect(
      (await fixture.links.links()).map((link) => link.managedSkillId),
      unorderedEquals([failed.id.value, skipped.id.value, added.id.value]),
    );
    expect(tester.widget<CupertinoSwitch>(_toggle).value, isTrue);
    await stopped.close();
    await fixture.close(tester);
  });

  testWidgets(
    'empty Workspace enables directly and preference follows account',
    (tester) async {
      final fixture = _Fixture();
      await tester.pumpWidget(fixture.app());
      await tester.pumpAndSettle();
      expect(_toggle, findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.text('Sign in')),
      );
      final signIn = container.read(cloudSignInViewModelProvider.notifier);

      Future<void> changeAccount(String id) async {
        await fixture.signIn(id);
        await signIn.refreshSession();
        await tester.pumpAndSettle();
      }

      await changeAccount('owner');
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<CupertinoSwitch>(_toggle).value, isTrue);
      expect(find.byKey(const Key('cloud-sync-all-confirm')), findsNothing);

      await changeAccount('other');
      expect(tester.widget<CupertinoSwitch>(_toggle).value, isFalse);
      await changeAccount('owner');
      expect(tester.widget<CupertinoSwitch>(_toggle).value, isTrue);
      await signIn.signOut();
      await tester.pumpAndSettle();
      expect(_toggle, findsNothing);
      await fixture.close(tester);
    },
  );

  testWidgets(
    'manual sync reflects the account runtime and its last feed check',
    (tester) async {
      final fixture = _Fixture();
      await fixture.signIn('owner');
      final states = StreamController<CloudSyncState>();
      await tester.pumpWidget(fixture.app(states: states.stream));
      await tester.pumpAndSettle();
      final nav = tester
          .widgetList<SettingsNavGroup>(find.byType(SettingsNavGroup))
          .toList();
      expect(nav.map((group) => group.label), ['App', 'Cloud', 'System']);
      final item = nav[1].children.single as SettingsNavItem;
      expect(item.key, const Key('settings-section-cloud'));
      expect(item.label, 'Multi-device sync');
      expect(
        find.text('Sync Skills across your Macs with your SkillDeck account.'),
        findsOneWidget,
      );
      final accountGroup = find.byWidgetPredicate(
        (w) => w is SettingsGroup && w.label == 'Account',
      );
      expect(
        find.descendant(of: accountGroup, matching: find.text('Free plan')),
        findsOneWidget,
      );
      final button = find.byKey(const Key('cloud-sync-now'));
      expect(button, findsNothing);
      void publish({
        bool checking = false,
        bool retryPending = false,
        Duration age = const Duration(minutes: 3),
      }) {
        states.add(
          CloudSyncState(
            accountId: 'owner',
            running: true,
            checking: checking,
            retryPending: retryPending,
            lastFeedCheck: DateTime.now().subtract(age),
          ),
        );
      }

      publish();
      await tester.pumpAndSettle();
      expect(tester.widget<AppButton>(button).onPressed, isNotNull);
      expect(find.text('Last sync: 3 minutes ago'), findsOneWidget);
      publish(checking: true);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<AppButton>(button).loading, isTrue);
      expect(tester.widget<AppButton>(button).onPressed, isNull);
      publish(retryPending: true);
      await tester.pumpAndSettle();
      expect(tester.widget<AppButton>(button).onPressed, isNull);
      expect(
        find.text('Sync is temporarily unavailable. Try again later.'),
        findsOneWidget,
      );
      publish(age: const Duration(seconds: 58));
      await tester.pumpAndSettle();
      expect(find.text('Synced just now'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Last sync: 1 minute ago'), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Last sync: 2 minutes ago'), findsOneWidget);
      publish(age: Duration.zero);
      await tester.pumpAndSettle();
      expect(find.text('Synced just now'), findsOneWidget);
      await states.close();
      await fixture.close(tester);
    },
  );

  testWidgets('scope counts and cross-filter search use the same catalog', (
    tester,
  ) async {
    await _browser(tester, [
      _installed('active', globalActivation()),
      _installed('alpha'),
      _installed('alphabet'),
    ]);
    final menu = find.byKey(const Key('scope-selector'));
    final container = ProviderScope.containerOf(tester.element(menu));
    container.read(skillSearchQueryProvider.notifier).setQuery('alpha');
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(find.text('Inactive (2)'), findsOneWidget);
    expect(find.text('Global (0)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('scope-option-global')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 results in “Inactive”'));
    await tester.pumpAndSettle();
    expect(container.read(skillSearchQueryProvider), 'alpha');
    expect(find.text('alphabet'), findsOneWidget);
    expect(find.text('active'), findsNothing);
  });
}

Future<void> _browser(WidgetTester tester, List<InstalledSkill> skills) async {
  await tester.pumpWidget(
    skillsManagerTestApp(
      workspaceRepository: FakeSkillsWorkspaceRepository(
        globalTargets: const [
          WorkspaceActivationTarget(
            agentId: 'claude-code',
            displayName: 'Claude Code',
            detected: true,
            location: '/synthetic/claude',
            scope: WorkspaceScope.global,
          ),
        ],
      ),
      overrides: [
        deviceAgentMembersProvider.overrideWithValue(
          const AsyncData({'claude-code'}),
        ),
      ],
      browserRepository: FakeSkillBrowserRepository(
        catalog: InstalledSkillCatalog(revision: 1, skills: skills),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

InstalledSkill _installed(
  String name, [
  List<SkillActivationLocation> activations = const [],
]) => InstalledSkill(
  id: WorkspaceSkillId(name),
  slotKey: name,
  displayName: name,
  description: 'Fixture description',
  contentHash: 'a' * 64,
  activationCount: activations.length,
  activations: activations,
);

final class _Fixture {
  _Fixture() {
    client = MockClient((request) async {
      if (request.url.path == '/v0/billing/account') {
        return http.Response(
          '{"status":"none","plan":null,"entitlements":[]}',
          200,
        );
      }
      if (request.url.path == '/api/auth/sign-out') {
        return http.Response('{}', 200);
      }
      if (request.url.path == '/api/auth/get-session') {
        return http.Response(
          jsonEncode({
            'user': {'id': account, 'email': 'fixture@example.test'},
            'session': {'expiresAt': '2099-01-01T00:00:00Z'},
          }),
          200,
        );
      }
      creates++;
      expect(request.method, 'POST');
      await beforeCreate?.call();
      throw http.ClientException('Synthetic offline response');
    });
    runtime = newRuntime();
  }

  CloudSyncRuntime newRuntime() => CloudSyncRuntime(
    accountId: 'owner',
    reconciler: cloud.Reconciler(
      api: cloud.CloudApi(client: client, origin: _origin, sessions: session),
      workspace: syncWorkspace,
      state: links,
      scratchDirectory: '/synthetic',
    ),
    diagnostics: AppDiagnostics.disabled(),
    onSignInRequired: () {},
  );

  final session = cloud.InMemoryCloudSessionStore();
  final links = cloud.InMemorySyncStateStore();
  final syncWorkspace = FakeSyncWorkspace();
  final repository = FakeSkillsWorkspaceRepository();
  final skills = <WorkspaceSkill>[];
  late final MockClient client;
  late CloudSyncRuntime runtime;
  var account = 'owner';
  var creates = 0;
  Future<void> Function()? beforeCreate;

  Future<void> signIn(String id) async {
    account = id;
    await session.write(
      cloud.StoredCloudSession(origin: _origin, token: 'fixture'),
    );
  }

  WorkspaceSkill add(String name, {bool linked = false}) {
    final source = cloud.PortableSource.git(
      locator: 'https://example.test/repo',
    );
    final id = WorkspaceSkillId(
      syncWorkspace.seed(source: source, name: name).id,
    );
    if (linked) {
      unawaited(
        runtime.runAction(
          (_) => links.put(
            cloud.SyncLink(
              managedSkillId: id.value,
              lineageId: 'lineage-${id.value}',
            ),
          ),
        ),
      );
    }
    final skill = WorkspaceSkill(
      id: id,
      slotKey: name,
      declaredName: name,
      displayName: name,
      description: 'Fixture',
      source: const SkillSourceProvenance(
        kind: WorkspaceSourceKind.git,
        locator: 'https://example.test/repo',
      ),
      currentRevision: SkillRevision(
        contentHash: 'a' * 64,
        fileCount: 1,
        byteSize: 1,
        acquiredAt: DateTime.utc(2026),
      ),
      activations: const [],
    );
    skills.add(skill);
    repository.publish(
      SkillsWorkspaceSnapshot(
        revision: skills.length,
        projectRoots: const [],
        skills: List.of(skills),
      ),
    );
    return skill;
  }

  Widget app({Stream<CloudSyncState>? states}) => skillsManagerTestApp(
    browserRepository: FakeSkillBrowserRepository(),
    workspaceRepository: repository,
    initialLocation: '/settings?section=cloud',
    overrides: [
      cloudOriginProvider.overrideWithValue(_origin),
      cloudSessionStoreProvider.overrideWithValue(session),
      cloudHttpClientProvider.overrideWithValue(client),
      cloudSyncRuntimeProvider.overrideWith((ref) => runtime),
      cloudSyncStateProvider.overrideWith(
        (ref) =>
            states ??
            ref
                .watch(cloudSyncRuntimeProvider)!
                .watch()
                .map(
                  (state) => CloudSyncState(
                    accountId: state.accountId,
                    links: state.links,
                    outcomes: state.outcomes,
                    starting: state.starting,
                    notice: state.notice,
                    bootstrapCompleted: true,
                  ),
                ),
      ),
    ],
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await runtime.close();
    client.close();
  }
}
