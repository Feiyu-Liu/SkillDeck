import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';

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

  testWidgets('Store in the sidebar opens the retained web view host', (
    tester,
  ) async {
    const pageKey = Key('test-store-page');
    await tester.pumpWidget(
      skillsManagerTestApp(
        browserRepository: FakeSkillBrowserRepository(),
        overrides: [
          storeWebViewContentProvider.overrideWithValue(
            const SizedBox(key: pageKey),
          ),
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
    final element = tester.element(find.byKey(pageKey));
    await tester.tap(find.byKey(const Key('nav-item-installed')));
    await tester.pumpAndSettle();
    expect(find.byKey(pageKey), findsNothing);
    await openStore();
    expect(tester.element(find.byKey(pageKey)), same(element));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
