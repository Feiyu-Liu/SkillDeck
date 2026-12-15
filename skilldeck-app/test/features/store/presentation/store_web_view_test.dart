import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';
import 'package:skills_manager/app/app_router.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/skills/skills_providers.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:skills_manager/shared/navigation/app_routes.dart';
import 'package:skills_manager/shared/widgets/app_sidebar.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/fake_skills_workspace_repository.dart';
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

  for (final (name, store, cloud, webSupported) in [
    ('missing Store origin', '', 'https://cloud.example.test', true),
    (
      'invalid Store origin',
      'https://store.example.test/skills',
      'https://cloud.example.test',
      true,
    ),
    ('missing Cloud origin', 'https://store.example.test', '', true),
    ('missing Windows Store origin', '', stagingCloudOrigin, false),
    ('missing Windows Cloud origin', stagingWebsiteOrigin, '', false),
  ]) {
    testWidgets('hides the Store entry and route with $name', (tester) async {
      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          overrides: [
            cloudPlatformSupportedProvider.overrideWithValue(true),
            storeWebViewSupportedProvider.overrideWithValue(webSupported),
            storeBrowserSupportedProvider.overrideWithValue(!webSupported),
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

  test('qualified Windows provides Cloud and Store checks', () async {
    final client = MockClient(
      (_) async => throw StateError('unexpected request'),
    );
    final workspace = FakeSkillsWorkspaceRepository();
    addTearDown(client.close);
    addTearDown(workspace.dispose);
    final container = ProviderContainer(
      overrides: [
        cloudPlatformSupportedProvider.overrideWithValue(true),
        storeWebViewSupportedProvider.overrideWithValue(false),
        storeBrowserSupportedProvider.overrideWithValue(true),
        cloudOriginDefineProvider.overrideWithValue(stagingCloudOrigin),
        storeWebOriginDefineProvider.overrideWithValue(stagingWebsiteOrigin),
        cloudHttpClientProvider.overrideWithValue(client),
        skillsWorkspaceRepositoryProvider.overrideWithValue(workspace),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(cloudSignInProvider), isNotNull);
    expect(container.read(storePublicApiProvider), isNotNull);
    expect(container.read(storeCheckRuntimeProvider), isNotNull);
    expect(
      container.read(storeWebOriginProvider),
      Uri.parse(stagingWebsiteOrigin),
    );
  });

  for (final (language, hint) in [
    ('en', 'Store (opens in your browser)'),
    ('zh', '商店（在浏览器中打开）'),
  ]) {
    testWidgets(
      'Windows opens Store externally and keeps the selected section ($language)',
      (tester) async {
        final opened = <Uri>[];
        await tester.pumpWidget(
          skillsManagerTestApp(
            locale: Locale(language),
            initialSettings: AppSettings(sidebarCollapsed: language == 'zh'),
            browserRepository: FakeSkillBrowserRepository(),
            overrides: [
              cloudPlatformSupportedProvider.overrideWithValue(true),
              storeWebViewSupportedProvider.overrideWithValue(false),
              storeBrowserSupportedProvider.overrideWithValue(true),
              storeWebOriginDefineProvider.overrideWithValue(
                stagingWebsiteOrigin,
              ),
              cloudOriginDefineProvider.overrideWithValue(stagingCloudOrigin),
              cloudHttpClientProvider.overrideWithValue(null),
              openStoreBrowserProvider.overrideWithValue(
                (url) async => opened.add(url),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nav-item-favorites')));
        await tester.pumpAndSettle();
        final sidebar = find.byType(AppSidebar);
        final router = ProviderScope.containerOf(tester.element(sidebar))
            .read(skillsRouterProvider);
        expect(
          router.configuration
              .findMatch(Uri.parse(AppRoutePaths.store))
              .isError,
          isTrue,
        );
        final item = find.byKey(const Key('nav-item-store'));
        expect(find.bySemanticsLabel(hint), findsOneWidget);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(item));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text(hint), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(hint)).dy,
          greaterThan(tester.getBottomLeft(item).dy),
        );
        await mouse.removePointer();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(opened, [Uri.parse('$stagingWebsiteOrigin/skills')]);
        expect(
          tester.widget<AppSidebar>(sidebar).selected,
          NavSection.favorites,
        );
        expect(find.byType(StoreWebViewHost), findsNothing);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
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
          cloudPlatformSupportedProvider.overrideWithValue(true),
          storeWebViewSupportedProvider.overrideWithValue(true),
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
    await tester.tap(find.byKey(const Key('nav-item-installed')));
    await tester.pumpAndSettle();
    expect(find.byKey(pageKey), findsNothing);
    await openStore();
    expect(tester.element(find.byKey(pageKey)), same(element));
    semantics.dispose();
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
