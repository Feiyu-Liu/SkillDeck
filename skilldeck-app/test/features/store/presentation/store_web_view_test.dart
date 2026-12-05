import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_manager/app/app_router.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:skills_manager/shared/navigation/app_routes.dart';
import 'package:skills_manager/shared/widgets/app_sidebar.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/skills_manager_test_app.dart';

void main() {
  test('Store navigation is restricted to the configured origin', () {
    final origin = Uri.parse('http://localhost:3000');
    for (final (target, mainFrame, decision) in [
      ('http://localhost:3000/skills', true, StoreNavigation.embed),
      ('http://localhost:3000/zh/skills', true, StoreNavigation.embed),
      (
        'http://localhost:3000/skills/category/writing',
        true,
        StoreNavigation.embed,
      ),
      (
        'http://localhost:3000/zh/skills/sample?template=one',
        true,
        StoreNavigation.embed,
      ),
      ('http://localhost:3000/', true, StoreNavigation.browser),
      ('http://localhost:3000/skills-extra', true, StoreNavigation.browser),
      (
        'http://localhost:3000/skills/../pricing',
        true,
        StoreNavigation.browser,
      ),
      ('https://example.test/skills', true, StoreNavigation.browser),
      ('http://localhost:3001/skills', true, StoreNavigation.browser),
      ('https://localhost:3000/skills', true, StoreNavigation.browser),
      ('skilldeck://store/sample', true, StoreNavigation.handoff),
      ('skilldeck://store/sample?x=1', true, StoreNavigation.ignore),
      ('javascript:alert(1)', true, StoreNavigation.ignore),
      ('file:///tmp/sample', true, StoreNavigation.ignore),
      ('https://user@example.test/', true, StoreNavigation.ignore),
      ('/relative', true, StoreNavigation.ignore),
      ('http://localhost:3000/preview', false, StoreNavigation.embed),
      ('https://example.test/skills', false, StoreNavigation.blockFrame),
      ('skilldeck://store/sample', false, StoreNavigation.blockFrame),
    ]) {
      expect(
        storeNavigation(origin, target, isMainFrame: mainFrame),
        decision,
        reason: target,
      );
    }
  });

  test('appends the Store token to the default User-Agent', () {
    expect(
      storeUserAgent('Mozilla/5.0 Safari/605.1', '1.2.3'),
      'Mozilla/5.0 Safari/605.1 SkillDeckApp/1.2.3',
    );
  });

  for (final (name, store, cloud) in [
    ('missing Store origin', '', 'https://cloud.example.test'),
    (
      'invalid Store origin',
      'https://store.example.test/skills',
      'https://cloud.example.test',
    ),
    ('missing Cloud origin', 'https://store.example.test', ''),
  ]) {
    testWidgets('hides the Store entry and route with $name', (tester) async {
      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          overrides: [
            cloudIsMacOSProvider.overrideWithValue(true),
            storeWebOriginDefineProvider.overrideWithValue(store),
            cloudOriginDefineProvider.overrideWithValue(cloud),
            cloudHttpClientProvider.overrideWithValue(null),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav-item-store')), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppSidebar)),
      );
      final router = container.read(skillsRouterProvider);
      expect(
        router.configuration.findMatch(Uri.parse(AppRoutePaths.store)).isError,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('nav-item-settings')));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        AppRoutePaths.settings,
      );
    });
  }

  testWidgets('Store in the sidebar opens the retained web view host', (
    tester,
  ) async {
    const pageKey = Key('test-store-page');
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      skillsManagerTestApp(
        browserRepository: FakeSkillBrowserRepository(),
        overrides: [
          cloudIsMacOSProvider.overrideWithValue(true),
          storeWebOriginDefineProvider.overrideWithValue(
            'https://store.example.test',
          ),
          cloudOriginDefineProvider.overrideWithValue(
            'https://cloud.example.test',
          ),
          cloudHttpClientProvider.overrideWithValue(null),
          storeWebViewContentProvider.overrideWithValue((origin) {
            expect(origin, Uri.parse('https://store.example.test'));
            return Semantics(
              key: pageKey,
              label: 'Store fixture',
              child: const SizedBox(),
            );
          }),
        ],
      ),
    );
    await tester.pumpAndSettle();
    Future<void> openStore() async {
      await tester.tap(find.byKey(const Key('nav-item-store')));
      await tester.pumpAndSettle();
    }

    await openStore();
    expect(find.byType(StoreWebViewHost), findsOneWidget);
    expect(find.bySemanticsLabel('Store fixture'), findsOneWidget);
    final element = tester.element(find.byKey(pageKey));
    Future<void> resize(bool active) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'skilldeck/store_live_resize',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('resizing', active),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await resize(true);
    expect(find.byKey(pageKey), findsNothing);
    expect(find.bySemanticsLabel('Store fixture'), findsNothing);
    expect(
      tester.element(find.byKey(pageKey, skipOffstage: false)),
      same(element),
    );
    await resize(true);
    await resize(false);
    expect(tester.element(find.byKey(pageKey)), same(element));
    expect(find.bySemanticsLabel('Store fixture'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-item-installed')));
    await tester.pumpAndSettle();
    expect(find.byKey(pageKey), findsNothing);
    await resize(true);
    await resize(false);
    await openStore();
    expect(tester.element(find.byKey(pageKey)), same(element));
    await tester.pumpWidget(const SizedBox.shrink());
    await resize(false);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
