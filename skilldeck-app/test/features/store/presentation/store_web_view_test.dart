import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/skills_manager_test_app.dart';

void main() {
  test('Store navigation is restricted to the configured origin', () {
    final origin = Uri.parse('http://localhost:3000');
    for (final (target, decision) in [
      ('http://localhost:3000/zh/skills', StoreNavigation.embed),
      ('http://localhost:3000/skills/category/writing', StoreNavigation.embed),
      ('https://example.test/skills', StoreNavigation.browser),
      ('http://localhost:3001/skills', StoreNavigation.browser),
      ('https://localhost:3000/skills', StoreNavigation.browser),
      ('skilldeck://store/sample', StoreNavigation.ignore),
      ('javascript:alert(1)', StoreNavigation.ignore),
      ('file:///tmp/sample', StoreNavigation.ignore),
      ('https://user@example.test/', StoreNavigation.ignore),
      ('/relative', StoreNavigation.ignore),
    ]) {
      expect(storeNavigation(origin, Uri.parse(target)), decision);
    }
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
