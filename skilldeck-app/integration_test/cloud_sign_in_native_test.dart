// Local Worker dev-mail output, the fixture website and a separately identified
// macOS build are required. The App uses an in-memory session and Workspace.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/app/app_router.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fake_skill_browser_repository.dart';
import '../test/support/skills_manager_test_app.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const logPath = String.fromEnvironment('SKILLDECK_LOCAL_WORKER_LOG');
  testWidgets(
    'Store opens native sign-in and follows App sign-in and sign-out',
    (tester) async {
      binding.platformDispatcher.semanticsEnabledTestValue = false;
      addTearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
      await MyTopProgressiveBlur.precache();
      await windowManager.ensureInitialized();
      await windowManager.setSize(const Size(800, 600));
      await windowManager.setOpacity(1);
      await windowManager.show();
      const worker = 'http://localhost:18794';
      const website = 'http://localhost:13094';
      final sessions = InMemoryCloudSessionStore();
      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          initialLocation: '/store',
          overrides: [
            cloudPlatformSupportedProvider.overrideWithValue(true),
            cloudOriginDefineProvider.overrideWithValue(worker),
            storeWebOriginDefineProvider.overrideWithValue(website),
            cloudSessionStoreProvider.overrideWithValue(sessions),
            cloudDeviceProvider.overrideWithValue(
              () async => CloudDevice(
                name: 'Acceptance',
                platform: CloudDevicePlatform.macos,
              ),
            ),
            cloudSyncRuntimeProvider.overrideWithValue(null),
            cloudSyncStateProvider.overrideWith(
              (ref) => Stream.value(const CloudSyncState()),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final view = find.byType(WebViewWidget);
      final container = ProviderScope.containerOf(tester.element(view));
      final web = tester.widget<WebViewWidget>(view).platform.params.controller;
      await web.runJavaScript(
        "location.assign('/skills/keynote-workshop-slides')",
      );
      // A real WK navigation is independent of the Flutter frame scheduler.
      // Listen to the fixture page's visible state after each load.
      Future<void> waitForPage(String expression) async {
        final limit = DateTime.now().add(const Duration(seconds: 15));
        while (DateTime.now().isBefore(limit)) {
          await tester.pump(const Duration(milliseconds: 100));
          if (await web.runJavaScriptReturningResult(expression) == true) {
            return;
          }
        }
        fail('The expected embedded Store state did not appear.');
      }

      const link =
          "document.querySelector('.st-pro-panel a[href*=\"/web/sign-in\"]')";
      await waitForPage(
        "!!($link)?.getClientRects().length && document.documentElement.classList.contains('sd-app')",
      );
      await web.runJavaScript("$link.click()");
      await tester.pumpAndSettle();
      final email = find.byKey(const ValueKey('cloud-email'));
      expect(email, findsOneWidget);
      final mailbox =
          't94-${DateTime.now().microsecondsSinceEpoch}@example.test';
      final log = File(logPath);
      final offset = await log.length();
      await tester.enterText(email, mailbox);
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      final data = await log
          .openRead(offset)
          .fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      final otp = RegExp(r'Local sign-in OTP: (\d{6})')
          .firstMatch(String.fromCharCodes(data))
          ?.group(1);
      expect(otp != null, isTrue);
      await tester.enterText(find.byKey(const ValueKey('cloud-code')), otp!);
      await tester.pumpAndSettle();
      await waitForPage(
        "document.querySelector('.st-pro-panel')?.innerText.includes('Free plan') === true",
      );
      expect(
        container
                .read(cloudSignInViewModelProvider)
                .value
                ?.verifiedAccount
                ?.email ==
            mailbox,
        isTrue,
      );
      await web.runJavaScript(
        "localStorage.setItem('t94-acceptance','present')",
      );
      final router = container.read(skillsRouterProvider);
      router.go('/settings?section=cloud');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      router.go('/store');
      await tester.pumpAndSettle();
      await waitForPage(
        "!!($link)?.getClientRects().length && localStorage.getItem('t94-acceptance') === null",
      );
      expect(await sessions.read(CloudServiceOrigin.parse(worker)), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: logPath.isEmpty,
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
