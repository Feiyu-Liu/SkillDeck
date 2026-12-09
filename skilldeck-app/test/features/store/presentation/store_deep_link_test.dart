import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart' hide WorkspaceSkill;
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/app/app_router.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/command_host/data/command_approval.dart';
import 'package:skills_manager/features/command_host/presentation/command_line_approval.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/skills_providers.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';
import 'package:skills_manager/features/store/presentation/store_deep_link.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/navigation/app_routes.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';

import '../../command_host/support/read_fixtures.dart';
import '../../command_host/support/write_repository.dart';

const _channel = 'skilldeck/store_links';
const _free = 'skilldeck://store/expenses';
const _other = 'skilldeck://store/pitch-decks';
const _freePath = '/v0/store/skills/expenses';
const _ready = 'Add "Expense Sheet from Receipts" to SkillDeck?';
const _otherReady = 'Add "Investor Pitch Decks" to SkillDeck?';
const _add = 'Add';

void main() {
  const invalid = [
    'https://store/expenses',
    'skilldeck://other/expenses',
    'skilldeck://store:80/expenses',
    'skilldeck://user:password@store/expenses',
    'skilldeck://store/expenses?',
    'skilldeck://store/expenses?token=synthetic-link',
    'skilldeck://store/expenses#',
    'skilldeck://store/Bad_Slug',
    'skilldeck://store/12a',
    'skilldeck://store/ab',
    'skilldeck://store/expenses/more',
    'skilldeck://store/expenses//',
    'skilldeck://store/',
    'skilldeck://store/%65xpenses',
    'skilldeck://store/expenses\n',
  ];

  test('accepts only a literal Store link with a valid slug', () {
    expect(parseStoreDeepLink(_free), 'expenses');
    expect(parseStoreDeepLink('$_free/'), 'expenses');
    expect(parseStoreDeepLink('skilldeck://store/a0-'), 'a0-');
    final max = 'a' * 64;
    expect(parseStoreDeepLink('skilldeck://store/$max'), max);
    expect(parseStoreDeepLink('skilldeck://store/${max}a'), isNull);
    for (final raw in invalid) {
      expect(parseStoreDeepLink(raw), isNull);
    }
  });

  late _Fixture f;
  setUp(() async => f = await _Fixture.create());
  tearDown(() async => f.close());

  testWidgets('malformed links open nothing and are never logged', (
    tester,
  ) async {
    await f.mount(tester);
    for (final raw in invalid) {
      await f.open(tester, raw);
    }
    expect(find.byType(StoreDeepLinkSheet), findsNothing);
    expect(f.service.requests, isEmpty);
    expect(f.logs.join(), isNot(contains('skilldeck://')));
    expect(f.logs.join(), isNot(contains(f.token)));
  });

  testWidgets('a Store web view navigation opens the existing confirmation', (
    tester,
  ) async {
    await f.mount(tester);
    final links = f.container.read(storeWebLinkProvider);
    final origin = Uri.parse('http://localhost:3000');
    expect(
      dispatchStoreNavigation(
        origin,
        const NavigationRequest(url: _free, isMainFrame: false),
        links.add,
      ),
      StoreNavigation.blockFrame,
    );
    await tester.pumpAndSettle();
    expect(find.byType(StoreDeepLinkSheet), findsNothing);
    expect(
      dispatchStoreNavigation(
        origin,
        const NavigationRequest(url: _free, isMainFrame: true),
        links.add,
      ),
      StoreNavigation.handoff,
    );
    await tester.pumpAndSettle();
    expect(find.text(_ready), findsOneWidget);
  });

  testWidgets('Store confirmation buttons fill both footer columns', (
    tester,
  ) async {
    await f.mount(tester);
    await f.open(tester, _free);
    final widths = <double>[];
    for (final label in ['Cancel', _add]) {
      final button = find.widgetWithText(AppButton, label);
      final content = find.descendant(of: button, matching: find.byType(Row));
      final padding = tester.widget<Padding>(
        find.ancestor(of: content, matching: find.byType(Padding)).first,
      );
      final width = tester.getSize(content).width + padding.padding.horizontal;
      expect(width, closeTo(tester.getSize(button).width, 1));
      widths.add(width);
    }
    expect(widths.first, closeTo(widths.last, 1));
  });

  testWidgets('holds only the newest cold or warm link behind approval', (
    tester,
  ) async {
    final cold = Completer<String?>();
    await f.mount(tester, cold: cold.future);
    final approvals = f.container.read(commandLineApprovalProvider.notifier);
    unawaited(
      approvals.present(
        CommandApprovalRequest(
          id: 'approval',
          subject: CommandApprovalRemoveSkills(['example']),
          expiresAt: DateTime.utc(2030),
        ),
      ),
    );
    await f.open(tester, _free);
    await f.open(tester, _other);
    cold.complete(_free);
    await tester.pumpAndSettle();
    expect(f.service.requests, isEmpty);
    approvals.deny();
    await tester.pumpAndSettle();
    expect(find.text(_otherReady), findsOneWidget);
    expect(f.service.requests.map((r) => r.path), [
      '/v0/store/skills/pitch-decks',
    ]);
  });

  testWidgets('keeps a valid cold link when a malformed link arrives', (
    tester,
  ) async {
    final cold = Completer<String?>();
    await f.mount(tester, cold: cold.future);
    await f.open(tester, 'skilldeck://store/Bad_Slug');
    cold.complete(_free);
    await tester.pumpAndSettle();
    expect(find.text(_ready), findsOneWidget);
  });

  testWidgets('loads the cold URL, replaces by slug, and ignores repeats', (
    tester,
  ) async {
    final reading = Completer<void>();
    f.beforeRequest = (path) async {
      if (path == _freePath) await reading.future;
    };
    await f.mount(tester, cold: Future.value(_free));
    expect(find.text('Opening the Store…'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text(_add), findsNothing);
    await f.open(tester, _free);
    expect(f.service.requests.where((r) => r.path == _freePath), hasLength(1));
    await f.open(tester, _other);
    reading.complete();
    await tester.pumpAndSettle();
    expect(find.text(_otherReady), findsOneWidget);
    expect(find.text(_ready), findsNothing);
    expect(f.workspace.installRequests, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(StoreDeepLinkSheet), findsNothing);
    expect(f.workspace.installRequests, isEmpty);
  });

  for (final conflict in [
    null,
    WorkspaceErrorCode.duplicateSkillSlot,
    WorkspaceErrorCode.sourceReplacementRequired,
  ]) {
    testWidgets(
      conflict == null
          ? 'Add closes and selects the new Skill'
          : 'Add closes and selects the already installed Channel (${conflict.name})',
      (tester) async {
        if (conflict != null) {
          f.workspace.current = testSnapshot(
            skills: [_installedStoreSkill('expenses')],
          );
          f.workspace.failures[1] = conflict;
        }
        await f.mount(tester, cold: Future.value(_free));
        expect(find.text(_ready), findsOneWidget);
        expect(
          find.text('Turn receipt photos into an expense sheet.'),
          findsOneWidget,
        );
        expect(f.workspace.installRequests, isEmpty);
        await tester.runAsync(() async {
          final add = Completer<void>();
          final addStarted = Completer<void>();
          f.beforeRequest = (path) async {
            if (path == '/v0/store/channels/expenses') {
              addStarted.complete();
              await add.future;
            }
          };
          final close = f.waitForClose();
          tester
              .widget<AppButton>(find.widgetWithText(AppButton, _add))
              .onPressed!();
          await addStarted.future.timeout(const Duration(seconds: 5));
          await tester.pump();
          expect(find.text(_ready), findsOneWidget);
          expect(
            tester
                .widget<AppButton>(find.widgetWithText(AppButton, _add))
                .loading,
            isTrue,
          );
          expect(
            tester
                .widget<AppButton>(find.widgetWithText(AppButton, 'Cancel'))
                .onPressed,
            isNull,
          );
          await f.open(tester, _other, settle: false);
          add.complete();
          await close.timeout(const Duration(seconds: 5));
        });
        await tester.pumpAndSettle();
        expect(find.byType(StoreDeepLinkSheet), findsNothing);
        final id = conflict == null
            ? 'installed-expenses'
            : 'existing-expenses';
        expect(
          f.router.routeInformationProvider.value.uri.path,
          '/installed/$id',
        );
        expect(f.workspace.installRequests.single.scope, WorkspaceScope.global);
        expect(f.workspace.installRequests.single.agentIds, isEmpty);
        expect(f.workspace.installRequests.single.storeOnly, isTrue);
        expect(
          f.service.requests,
          isNot(
            contains((method: 'GET', path: '/v0/store/skills/pitch-decks')),
          ),
        );
        expect(f.authorization, everyElement(isNull));
        expect(f.logs.join(), isNot(contains(f.token)));
        expect(f.logs.join(), isNot(contains('skilldeck://')));
      },
    );
  }

  testWidgets('unexpected Add errors stay in the sheet with safe diagnostics', (
    tester,
  ) async {
    await f.mount(tester, cold: Future.value(_free));
    f.appVersion = () async => throw ArgumentError(f.token);
    await tester.tap(find.text(_add));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not reach the SkillDeck Store. Try again later.'),
      findsOneWidget,
    );
    expect(find.text('Close'), findsOneWidget);
    expect(f.logs.join(), contains('store.add'));
    expect(f.logs.join(), isNot(contains(f.token)));
  });

  for (final (code, occupant, message) in [
    (
      WorkspaceErrorCode.repositoryBusy,
      null,
      'Another operation is using the repository.',
    ),
    (
      WorkspaceErrorCode.duplicateSkillSlot,
      testSkill(id: 'git-expenses', slot: 'expenses'),
      'The skill conflicts with an installed Skill Slot.',
    ),
    (
      WorkspaceErrorCode.sourceReplacementRequired,
      _installedStoreSkill('other-channel'),
      'A managed Skill already uses this Skill Slot. Replace its source to continue.',
    ),
  ]) {
    testWidgets('Add keeps the sheet open and shows ${code.name}', (
      tester,
    ) async {
      if (occupant != null) {
        f.workspace.current = testSnapshot(skills: [occupant]);
      }
      f.workspace.failures[1] = code;
      late Completer<void> completed;
      await f.mount(
        tester,
        onAdding: (adding) {
          if (!adding) completed.complete();
        },
      );
      await tester.runAsync(() async {
        completed = Completer<void>();
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, _add))
            .onPressed!();
        await completed.future.timeout(const Duration(seconds: 8));
        final downloads = await f.repository.prepareDownloads();
        final deadline = Stopwatch()..start();
        for (;;) {
          final releases = await downloads
              .list()
              .where((entry) => p.basename(entry.path).startsWith('release-'))
              .toList();
          if (releases.isEmpty ||
              !Platform.isWindows ||
              deadline.elapsed >= const Duration(seconds: 1)) {
            expect(releases, isEmpty);
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(find.byType(StoreDeepLinkSheet), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(find.text(_ready), findsNothing);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text(_add), findsNothing);
      expect(f.router.routeInformationProvider.value.uri.path, '/installed');
      expect(f.logs.join(), isNot(contains('sensitive text')));
    });
  }

  for (final (scenario, slug, message, action, onAdd) in [
    ('not found', 'missing', 'This Skill is not in the Store.', null, false),
    (
      'unavailable',
      'expenses',
      'Could not reach the SkillDeck Store. Try again later.',
      null,
      false,
    ),
    (
      'unconfigured',
      'expenses',
      'Could not reach the SkillDeck Store. Try again later.',
      null,
      false,
    ),
    (
      'needs sign-in',
      'expenses',
      'This Skill needs SkillDeck Pro. Sign in to SkillDeck first.',
      'Sign in',
      true,
    ),
    (
      'needs Pro',
      'expenses',
      'This Skill needs SkillDeck Pro.',
      'See plans',
      true,
    ),
    (
      'needs update',
      'expenses',
      'This Skill needs a newer SkillDeck. Update SkillDeck, then try again.',
      null,
      true,
    ),
    (
      'withdrawn',
      'expenses',
      'This Skill is no longer offered in the Store.',
      null,
      true,
    ),
  ]) {
    testWidgets('shows $scenario with the specified actions', (tester) async {
      final channel = f.service.storeChannels['expenses']!;
      final release = f.service.storeReleases[('expenses', 'first')]!;
      switch (scenario) {
        case 'unavailable':
          f.beforeRequest = (_) async {
            throw http.ClientException('synthetic network failure');
          };
        case 'unconfigured':
          f.configured = false;
        case 'needs sign-in':
        case 'needs Pro':
          channel['tier'] = 'pro';
          (release['manifest'] as Map)['entitlement'] = 'pro';
          if (scenario == 'needs Pro') f.account = 'fixture';
        case 'needs update':
          (release['manifest'] as Map)['minAppVersion'] = '99.0.0';
        case 'withdrawn':
          release['state'] = 'withdrawn';
          release['withdrawnAt'] = release['publishedAt'];
      }
      await f.mount(tester, cold: Future.value('skilldeck://store/$slug'));
      if (onAdd) {
        expect(find.text(_ready), findsOneWidget);
        await tester.tap(find.text(_add));
        await tester.pumpAndSettle();
      }
      expect(find.text(message), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text(_add), findsNothing);
      expect(
        find.text('Sign in'),
        action == 'Sign in' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('See plans'),
        action == 'See plans' ? findsOneWidget : findsNothing,
      );
      expect(f.workspace.installRequests, isEmpty);
      final messenger = tester.binding.defaultBinaryMessenger;
      if (action == 'See plans') {
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        String? launched;
        messenger.setMockMethodCallHandler(launcher, (call) async {
          launched = (call.arguments as Map)['url'] as String;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
        await tester.tap(find.text(action!));
        await tester.pumpAndSettle();
        expect(launched, 'https://skilldeck.cc/pricing');
      } else if (action == 'Sign in') {
        await tester.tap(find.text(action!));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('cloud-email')), findsOneWidget);
        expect(f.readDeviceCalls, 0);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      } else {
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
      expect(find.byType(StoreDeepLinkSheet), findsNothing);
    });
  }
}

WorkspaceSkill _installedStoreSkill(String channelId) => WorkspaceSkill(
  id: WorkspaceSkillId('existing-expenses'),
  slotKey: 'expenses',
  declaredName: 'expenses',
  displayName: 'Expenses',
  description: 'A previously installed release.',
  source: SkillSourceProvenance(
    kind: WorkspaceSourceKind.cloudRelease,
    locator: 'https://cloud.example.test',
    cloudRelease: (
      origin: 'https://cloud.example.test',
      channelId: channelId,
      releaseId: 'previous-release',
      slug: channelId,
      displayLabel: 'Expenses',
    ),
  ),
  currentRevision: SkillRevision(
    contentHash: 'previous-content',
    fileCount: 1,
    byteSize: 100,
    acquiredAt: DateTime.utc(2026),
  ),
  activations: const [],
);

class _Fixture {
  _Fixture(this.cache);

  static Future<_Fixture> create() async =>
      _Fixture(await Directory.systemTemp.createTemp('store-deep-link-'));

  final Directory cache;
  final service = FakeCloudService()..seedStoreListings();
  final workspace = WriteRepository();
  final logs = <String>[];
  final authorization = <String?>[];
  final origin = CloudServiceOrigin.parse('https://cloud.example.test');
  late final token = service.session('fixture');
  late final GoRouter router;
  late final StoreRepository repository;
  late final ProviderContainer container;
  final observer = SkillsRootObserver();
  Future<void> Function(String path)? beforeRequest;
  Future<String> Function() appVersion = () async => '1.1.7';
  String? account;
  var readDeviceCalls = 0;
  var configured = true;
  var _mounted = false;

  Future<void> mount(
    WidgetTester tester, {
    Future<String?>? cold,
    ValueChanged<bool>? onAdding,
  }) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel(_channel);
    messenger.setMockMethodCallHandler(channel, (_) async => await cold);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    service.beforeRequest = (request) async {
      authorization.add(request.headers['authorization']);
      await beforeRequest?.call(request.url.path);
    };
    final sessions = InMemoryCloudSessionStore();
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    final api = StoreApi(
      CloudApi(origin: origin, client: service.client, sessions: sessions),
    );
    repository = StoreRepository(
      api: api,
      origin: origin,
      authenticatedApi: (_) => api,
      workspace: workspace,
      appVersion: () => appVersion(),
      locale: () => 'en',
      accountId: () => account,
      entitlements: () => {},
      cacheDirectory: () async => cache,
    );
    router = GoRouter(
      navigatorKey: rootNavigatorKey,
      observers: [observer],
      initialLocation: '/installed',
      routes: [
        GoRoute(
          name: AppRouteNames.installed,
          path: '/installed',
          builder: (_, _) => onAdding == null
              ? const SizedBox.expand()
              : StoreDeepLinkSheet(slug: 'expenses', onAdding: onAdding),
          routes: [
            GoRoute(
              name: AppRouteNames.skillDetail,
              path: ':skillId',
              builder: (_, _) => const SizedBox.expand(),
            ),
          ],
        ),
      ],
    );
    container = ProviderContainer(
      overrides: [
        skillsRouterProvider.overrideWithValue(router),
        skillsRootObserverProvider.overrideWithValue(observer),
        skillsWorkspaceRepositoryProvider.overrideWithValue(workspace),
        storeRepositoryProvider.overrideWithValue(
          configured ? repository : null,
        ),
        appDiagnosticsProvider.overrideWithValue(
          AppDiagnostics.debug(writer: logs.add),
        ),
        cloudSignInProvider.overrideWithValue(
          CloudSignIn(
            origin: origin,
            client: service.client,
            store: InMemoryCloudSessionStore(),
          ),
        ),
        cloudDeviceProvider.overrideWithValue(() {
          readDeviceCalls++;
          return Future.value(
            CloudDevice(name: 'Fixture', platform: CloudDevicePlatform.macos),
          );
        }),
      ],
    );
    // Make Settings' existing sign-in action ready before the sheet uses it.
    _mounted = true;
    await container.read(cloudSignInViewModelProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp.router(
          routerConfig: router,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // ignore: deprecated_member_use
          builder: (_, child) => CupertinoUiCompatibilityBridge(
            child: Stack(
              fit: StackFit.expand,
              children: [child!, const StoreDeepLinkHost()],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    String url, {
    bool settle = true,
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel,
      const StandardMethodCodec().encodeMethodCall(MethodCall('open', url)),
      (_) {},
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> waitForClose() {
    final route = observer.top.value!;
    final closed = Completer<void>();
    void listener() {
      if (observer.top.value != route) {
        observer.top.removeListener(listener);
        closed.complete();
      }
    }

    observer.top.addListener(listener);
    return closed.future;
  }

  Future<void> close() async {
    if (_mounted) {
      container.dispose();
      router.dispose();
    }
    observer.top.dispose();
    service.client.close();
    await workspace.publications.close();
    await cache.delete(recursive: true);
  }
}
