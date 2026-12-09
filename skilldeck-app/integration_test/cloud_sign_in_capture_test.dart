import 'package:next_ui/next_ui.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/settings/presentation/view_models/appearance_mode.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fake_skill_browser_repository.dart';
import '../test/support/skills_manager_test_app.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const output = String.fromEnvironment('SKILLDECK_CAPTURE_DIRECTORY');
  testWidgets(
    'captures native email and code dialogs without personal data',
    (tester) async {
      binding.platformDispatcher.semanticsEnabledTestValue = false;
      addTearDown(binding.platformDispatcher.clearSemanticsEnabledTestValue);
      await MyTopProgressiveBlur.precache();
      await windowManager.ensureInitialized();
      await windowManager.setSize(const Size(800, 600));
      await windowManager.setOpacity(1);
      await windowManager.show();
      await Directory(output).create(recursive: true);
      const mailbox = 'capture@example.test';
      for (final locale in ['en', 'zh']) {
        for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
          final key = GlobalKey();
          final client = MockClient(
            (r) async => http.Response(
              jsonEncode(switch (r.url.path) {
                '/app/sign-in/start' => {
                  'attempt_id': 'fixture',
                  'expires_in': 600,
                },
                '/app/sign-in/send' => {'sent': true},
                _ => null,
              }),
              200,
            ),
          );
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: skillsManagerTestApp(
                browserRepository: FakeSkillBrowserRepository(),
                initialLocation: '/settings?section=cloud',
                locale: Locale(locale),
                overrides: [
                  initialAppearanceModeProvider.overrideWithValue(mode),
                  cloudPlatformSupportedProvider.overrideWithValue(true),
                  cloudOriginDefineProvider.overrideWithValue(
                    'http://localhost:18794',
                  ),
                  storeWebOriginDefineProvider.overrideWithValue(''),
                  cloudSessionStoreProvider.overrideWithValue(
                    InMemoryCloudSessionStore(),
                  ),
                  cloudHttpClientProvider.overrideWithValue(client),
                  cloudDeviceProvider.overrideWithValue(
                    () async => CloudDevice(
                      name: 'Fixture',
                      platform: CloudDevicePlatform.macos,
                    ),
                  ),
                  cloudSyncRuntimeProvider.overrideWithValue(null),
                  cloudSyncStateProvider.overrideWith(
                    (ref) => Stream.value(const CloudSyncState()),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(locale == 'en' ? 'Sign in' : '登录'));
          await tester.pumpAndSettle();
          for (final phase in ['email', 'code']) {
            OverlayEntry? mask;
            if (phase == 'code') {
              await tester.enterText(
                find.byKey(const ValueKey('cloud-email')),
                mailbox,
              );
              await tester.pump();
              await tester.tap(find.text(locale == 'en' ? 'Continue' : '继续'));
              await tester.pumpAndSettle();
              final subtitle = find.textContaining(mailbox);
              final rich = find.descendant(
                of: subtitle,
                matching: find.byType(RichText),
              );
              final paragraph = tester.renderObject<RenderParagraph>(rich);
              final text = paragraph.text.toPlainText();
              final start = text.indexOf(mailbox);
              final boxes = paragraph.getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + mailbox.length,
                ),
              );
              expect(boxes, isNotEmpty);
              final offset = paragraph.localToGlobal(Offset.zero);
              mask = OverlayEntry(
                builder: (_) => Stack(
                  children: [
                    for (final box in boxes)
                      Positioned.fromRect(
                        rect: box.toRect().shift(offset).inflate(2),
                        child: const ColoredBox(color: Color(0xff858585)),
                      ),
                  ],
                ),
              );
              Overlay.of(
                tester.element(subtitle),
                rootOverlay: true,
              ).insert(mask);
              await tester.pump();
            }
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            await File('$output/$phase-$locale-${mode.name}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            mask?.remove();
          }
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          client.close();
        }
      }
    },
    skip: output.isEmpty,
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
