import 'dart:async';

import 'package:skills_manager/shared/widgets/app_progress_bar.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:skills_manager/features/settings/settings_providers.dart';
import 'package:skills_manager/features/settings/data/skills_manager_runtime.dart';
import 'package:skills_manager/shared/failures/app_failure_reporter.dart';

import '../../../support/fake_skills_workspace_repository.dart';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextField;
import 'package:next_ui/next_ui.dart' show NeoSwitch;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/settings/data/app_settings_store.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/skills_manager_test_app.dart';

const _origin = 'https://cloud.example.test';
const _email = 'sign-in-only@example.test';
const _token = 'sign-in-only-token';

final _originValue = CloudServiceOrigin.parse(_origin);
final _signInButton = find.text('Sign in');
final _signOutButton = find.text('Sign out');

void main() {
  // The sign-in fields stay editable while busy, so a blinking cursor would
  // otherwise keep pumpAndSettle advancing the resend countdown.
  setUp(() => EditableText.debugDeterministicCursor = true);
  tearDown(() => EditableText.debugDeterministicCursor = false);
  const mb = 1024 * 1024;
  for (final (name, used, limit, pro, refused, expected, warn) in [
    ('older service', 12000000, null, false, false, '12 MB used', false),
    (
      'under threshold',
      80 * mb - 1,
      100 * mb,
      false,
      false,
      '80.0 MB of 100 MB used',
      false,
    ),
    (
      'at threshold',
      80 * mb,
      100 * mb,
      false,
      false,
      '80 MB of 100 MB used',
      true,
    ),
    (
      'Free refusal before billing refresh',
      12 * mb,
      100 * mb,
      false,
      true,
      '12 MB of 100 MB used',
      false,
    ),
    ('full Pro', 2048 * mb, 2048 * mb, true, true, '2 GB of 2 GB used', true),
    (
      'above downgraded limit',
      120 * mb,
      100 * mb,
      false,
      true,
      '120 MB of 100 MB used',
      true,
    ),
  ]) {
    testWidgets('Cloud quota in Settings: $name', (tester) async {
      final store = InMemoryCloudSessionStore();
      await store.write(
        StoredCloudSession(origin: _originValue, token: _token),
      );
      final client = MockClient(
        (request) async => request.url.path == '/v0/billing/account'
            ? _json({
                'status': pro ? 'active' : 'none',
                'entitlements': [if (pro) 'pro'],
                'syncUsedBytes': used,
                'syncLimitBytes': ?limit,
              })
            : _json({
                'user': {'id': 'account', 'email': _email},
                'session': {'expiresAt': '2027-12-01T00:00:00Z'},
              }),
      );
      await _pumpSettings(
        tester,
        store,
        client,
        syncState: CloudSyncState(
          accountId: 'account',
          notice: refused ? CloudSyncNotice.storageLimit : null,
        ),
      );
      final row = find.text("${pro ? 'Pro' : 'Free'} plan · $expected");
      expect(row, findsOneWidget);
      if (limit != null) {
        final span = tester.widget<Text>(row).textSpan! as TextSpan;
        expect(
          span.children!.single.style?.color,
          warn ? AppPalette.of(tester.element(row)).warningStrong : null,
        );
        final bar = tester.widget<AppProgressBar>(
          find.byKey(const Key('cloud-quota-bar')),
        );
        expect(bar.progress, used / limit);
        // The track spans the full bar, not only the filled part.
        expect(
          tester.getSize(find.byKey(const Key('cloud-quota-bar'))).width,
          280,
        );
        expect(
          bar.color,
          warn ? AppPalette.of(tester.element(row)).warningStrong : null,
        );
      } else {
        expect(find.byKey(const Key('cloud-quota-bar')), findsNothing);
      }
      final upgrade = find.text('Upgrade');
      if (refused && !pro) {
        await tester.drag(find.text(_email), const Offset(0, -350));
        await tester.pumpAndSettle();
        final messenger = tester.binding.defaultBinaryMessenger;
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        String? opened;
        messenger.setMockMethodCallHandler(launcher, (call) async {
          opened = (call.arguments as Map)['url'] as String;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
        await tester.tap(upgrade);
        await tester.pumpAndSettle();
        expect(opened, 'https://skilldeck.cc/pricing');
      } else {
        expect(upgrade, findsNothing);
      }
    });
  }

  testWidgets(
    'stopped notice retries startup and remains recoverable after another failure',
    (tester) async {
      var startups = 0;
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      const connectivity = MethodChannel(
        'dev.fluttercommunity.plus/connectivity_status',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathChannel,
        (call) async {
          if (call.method == 'getApplicationSupportDirectory') startups++;
          throw PlatformException(code: 'synthetic_failure');
        },
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        (_) async => null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathChannel,
          null,
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          connectivity,
          null,
        );
      });
      final store = InMemoryCloudSessionStore();
      await store.write(
        StoredCloudSession(origin: _originValue, token: _token),
      );
      final client = _cloudClient(
        (_) async => _json({
          'user': {'id': 'retry-account', 'email': _email},
          'session': {'expiresAt': '2027-12-01T00:00:00Z'},
        }),
      );
      addTearDown(client.close);
      final workspace = FakeSkillsWorkspaceRepository();
      final localRuntime = SkillsManagerRuntime(
        repositoryRoot: '/synthetic',
        settings: const AppSettings(),
        diagnostics: AppDiagnostics.disabled(),
        failureReporter: AppFailureReporter(AppDiagnostics.disabled()),
        workspace: workspace,
      );
      addTearDown(() => unawaited(localRuntime.close()));
      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          initialLocation: '/settings?section=cloud',
          overrides: [
            skillsManagerRuntimeProvider.overrideWithValue(localRuntime),
            cloudPlatformSupportedProvider.overrideWithValue(true),
            cloudOriginDefineProvider.overrideWithValue(_origin),
            cloudSessionStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWithValue(client),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(startups, 1);
      final retry = find.byKey(const Key('cloud-sync-retry'));
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(startups, 2);
      expect(retry, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  for (final (name, origin, platformSupported) in [
    ('without an origin', '', true),
    ('with an invalid origin', 'https://cloud.example.test/path', true),
    ('on unqualified Windows', _origin, windowsCloudQualified),
  ]) {
    testWidgets('hides the Cloud section and builds no client $name', (
      tester,
    ) async {
      var clientBuilds = 0;
      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          initialLocation: '/settings?section=cloud',
          overrides: [
            cloudPlatformSupportedProvider.overrideWithValue(platformSupported),
            cloudOriginDefineProvider.overrideWithValue(origin),
            cloudHttpClientProvider.overrideWith((ref) {
              clientBuilds++;
              return null;
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SkillDeck Cloud'), findsNothing);
      expect(find.byKey(const Key('settings-section-cloud')), findsNothing);
      expect(clientBuilds, 0);
    });
  }

  for (final (locale, title, detail) in [
    (
      'en',
      'Sync Resources',
      'Logos, colours, fonts and other Resources sync with your SkillDeck account.',
    ),
    ('zh', '同步素材', '标志、颜色、字体等素材会与你的 SkillDeck 账号同步。'),
  ]) {
    testWidgets(
      'Resource Sync defaults on and can be turned off and on ($locale)',
      (tester) async {
        final previous = SharedPreferencesAsyncPlatform.instance;
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
        final store = InMemoryCloudSessionStore();
        final client = _cloudClient((request) async {
          expect(request.url.path, '/api/auth/get-session');
          return _json({
            'user': {'id': 'resource-account', 'email': _email},
            'session': {'expiresAt': '2027-01-01T00:00:00Z'},
          });
        });
        addTearDown(client.close);
        final toggle = find.byKey(const Key('cloud-sync-resources'));
        await _pumpSettings(tester, store, client, locale: Locale(locale));
        expect(toggle, findsNothing);
        await store.write(
          StoredCloudSession(origin: _originValue, token: _token),
        );
        // Reopen the settings with a fresh session owner.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await _pumpSettings(tester, store, client, locale: Locale(locale));
        expect(toggle, findsNothing);
        expect(find.text(title), findsNothing);
        expect(
          find.text(locale == 'zh' ? '这台设备' : 'This device'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await _pumpSettings(
          tester,
          store,
          client,
          locale: Locale(locale),
          overrides: [resourceLibraryEnabledProvider.overrideWithValue(true)],
        );
        expect(find.text(title), findsOneWidget);
        expect(find.text(detail), findsOneWidget);
        expect(tester.widget<NeoSwitch>(toggle).value, isTrue);
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<NeoSwitch>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<NeoSwitch>(toggle).value, isTrue);
      },
    );
  }

  testWidgets('email, resend, fresh attempt, paste and sign-out', (
    tester,
  ) async {
    final store = InMemoryCloudSessionStore();
    var starts = 0;
    var sends = 0;
    var verifies = 0;
    late String state;
    await _pumpSettings(
      tester,
      store,
      _cloudClient((r) async {
        switch (r.url.path) {
          case '/app/sign-in/start':
            state = (jsonDecode(r.body) as Map)['state'] as String;
            return _json({
              'attempt_id': 'attempt-${++starts}',
              'expires_in': 600,
            });
          case '/app/sign-in/send':
            sends++;
            expect(
              (jsonDecode(r.body) as Map)['attempt_id'],
              'attempt-$starts',
            );
            return _json({'sent': true});
          case '/app/sign-in/verify':
            if (++verifies == 1) return _json({'error': 'wrong_code'}, 400);
            return _json({'code': 'one-time', 'state': state});
          case '/app/token':
            return _json({'access_token': _token, 'token_type': 'bearer'});
          case '/api/auth/get-session':
            return _json({
              'user': {'id': 'account', 'email': _email},
              'session': {'expiresAt': '2027-01-01T00:00:00Z'},
            });
          case '/api/auth/sign-out':
            return _json({'success': true});
          default:
            fail('Unexpected request');
        }
      }),
    );
    await tester.tap(_signInButton);
    await tester.pumpAndSettle();
    final email = find.byKey(const ValueKey('cloud-email'));
    final code = find.byKey(const ValueKey('cloud-code'));
    await tester.tap(find.text('Continue'));
    expect(starts, 0);
    await tester.enterText(email, _email);
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(code, findsOneWidget);
    expect(sends, 1);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.text('Resend'));
    await tester.pumpAndSettle();
    expect(sends, 2);
    expect(starts, 1);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(starts, 2);
    await tester.enterText(code, '12345');
    expect(verifies, 0);
    await tester.enterText(code, '123456');
    await tester.pumpAndSettle();
    expect(code, findsOneWidget);
    await tester.enterText(code, '654321');
    await tester.pumpAndSettle();
    expect(verifies, 2);
    expect((await store.read(_originValue))?.token, _token);
    await tester.tap(_signOutButton);
    await tester.pumpAndSettle();
    expect(await store.read(_originValue), isNull);
  });

  testWidgets(
    'sign-in fields refuse edits while busy without turning read-only',
    (tester) async {
      final store = InMemoryCloudSessionStore();
      final verify = Completer<void>();
      late String state;
      await _pumpSettings(
        tester,
        store,
        _cloudClient((r) async {
          switch (r.url.path) {
            case '/app/sign-in/start':
              state = (jsonDecode(r.body) as Map)['state'] as String;
              return _json({'attempt_id': 'attempt', 'expires_in': 600});
            case '/app/sign-in/send':
              return _json({'sent': true});
            case '/app/sign-in/verify':
              await verify.future;
              return _json({'error': 'wrong_code'}, 400);
            default:
              fail('Unexpected request');
          }
        }),
      );
      await tester.tap(_signInButton);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('cloud-email')), _email);
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      final code = find.byKey(const ValueKey('cloud-code'));
      // The sixth digit submits the code; verification is still pending.
      await tester.enterText(code, '123456');
      await tester.pump();
      final field = tester.widget<CupertinoTextField>(code);
      // macOS accessibility aborts when a field turns read-only as its value
      // changes, so busy fields stay editable and refuse the edit instead.
      expect(field.readOnly, isFalse);
      await tester.enterText(code, '999999');
      await tester.pump();
      expect(field.controller!.text, '123456');
      verify.complete();
      await tester.pumpAndSettle();
      expect(state, isNotEmpty);
      await tester.enterText(code, '65432');
      await tester.pump();
      expect(field.controller!.text, '65432');
    },
  );

  for (final (error, status, delay, message, verify) in [
    ('invalid_email', 400, null, 'Enter a valid email address.', false),
    ('wrong_code', 400, null, "That code isn't right. Try again.", true),
    ('code_expired', 400, null, 'This code has expired. Send a new one.', true),
    (
      'attempt_expired',
      400,
      null,
      'Sign-in timed out. Enter your email again.',
      true,
    ),
    (
      'too_many_attempts',
      403,
      null,
      'Too many attempts. Request a new code.',
      true,
    ),
    ('throttled', 429, 3, 'Too many requests. Try again in 3 seconds.', false),
    ('throttled', 429, null, 'Too many requests. Try again later.', false),
    ('invalid_request', 400, null, "Couldn't sign in. Try again later.", false),
    ('unknown', 400, null, "Couldn't sign in. Try again later.", false),
    (
      'network',
      0,
      null,
      "Couldn't reach SkillDeck Cloud. Check your connection and try again.",
      false,
    ),
  ]) {
    testWidgets('$error ($delay) displays inline and allows recovery', (
      tester,
    ) async {
      var starts = 0, sends = 0, verifications = 0;
      var failed = false;
      late String state;
      final store = InMemoryCloudSessionStore();
      await _pumpSettings(
        tester,
        store,
        _cloudClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/start')) {
            state = (jsonDecode(request.body) as Map)['state'] as String;
            return _json({
              'attempt_id': 'attempt-${++starts}',
              'expires_in': 600,
            });
          }
          if (path.endsWith('/send')) sends++;
          if (path.endsWith('/verify')) verifications++;
          if (!failed && path.endsWith(verify ? '/verify' : '/send')) {
            failed = true;
            if (error == 'network') throw http.ClientException('offline');
            return http.Response(
              jsonEncode({'error': error}),
              status,
              headers: {if (delay != null) 'Retry-After': '$delay'},
            );
          }
          return switch (path) {
            '/app/sign-in/send' => _json({'sent': true}),
            '/app/sign-in/verify' => _json({'state': state, 'code': 'once'}),
            '/app/token' => _json({
              'access_token': _token,
              'token_type': 'Bearer',
            }),
            '/api/auth/get-session' => _json({
              'user': {'id': 'account', 'email': _email},
              'session': {'expiresAt': '2027-01-01T00:00:00Z'},
            }),
            _ => throw StateError('unexpected path'),
          };
        }),
      );
      final email = find.byKey(const ValueKey('cloud-email'));
      final code = find.byKey(const ValueKey('cloud-code'));
      await tester.tap(_signInButton);
      await tester.pumpAndSettle();
      await tester.enterText(email, _email);
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      if (verify) {
        await tester.enterText(code, '123456');
        await tester.pumpAndSettle();
      }
      expect(find.text(message), findsOneWidget);
      if (delay != null) {
        await tester.tap(find.text('Continue'));
        expect(sends, 1);
        await tester.pump(Duration(seconds: delay));
      }
      if (error == 'code_expired') {
        await tester.tap(find.text('Resend'));
        await tester.pumpAndSettle();
        expect(sends, 2);
        expect(starts, 1);
      } else if (error != 'wrong_code') {
        expect(email, findsOneWidget);
        if (error == 'invalid_email') {
          await tester.enterText(email, 'corrected@example.test');
          await tester.pump();
        }
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        if (verify) expect(starts, 2);
      }
      await tester.enterText(code, '654321');
      await tester.pumpAndSettle();
      expect(verifications, verify ? 2 : 1);
      expect((await store.read(_originValue))?.token, _token);
    });
  }

  testWidgets('automatic session check keeps the offline row visible', (
    tester,
  ) async {
    final store = InMemoryCloudSessionStore();
    await store.write(StoredCloudSession(origin: _originValue, token: _token));
    final check = Completer<http.Response>();
    var requests = 0;
    await _pumpSettings(
      tester,
      store,
      _cloudClient((_) async {
        requests++;
        return requests == 1 ? http.Response('', 503) : check.future;
      }),
    );
    const offline = 'Offline. Your session could not be checked.';
    expect(find.text(offline), findsOneWidget);

    await tester.pump(const Duration(seconds: 17));
    expect(requests, 2);
    expect(find.text('Checking your session…'), findsNothing);
    expect(find.text(offline), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(_signOutButton, findsOneWidget);

    check.complete(http.Response('null', 200));
    await tester.pumpAndSettle();
    expect(_signInButton, findsOneWidget);
    expect(find.text(offline), findsNothing);
  });

  testWidgets(
    'displays the cached account at offline launch and can sign out',
    (tester) async {
      final store = InMemoryCloudSessionStore();
      await store.write(
        StoredCloudSession(
          origin: _originValue,
          token: _token,
          account: CloudAccount(
            id: 'example-account',
            email: _email,
            sessionExpiresAt: DateTime.utc(2027),
          ),
        ),
      );
      await _pumpSettings(
        tester,
        store,
        _cloudClient((request) async {
          throw http.ClientException('offline fixture', request.url);
        }),
        locale: const Locale('zh'),
      );

      expect(find.text(_email), findsOneWidget);
      expect(find.text('当前离线，暂时无法检查登录状态。'), findsOneWidget);
      expect((await store.read(_originValue))?.token, _token);
      await tester.tap(find.text('退出登录'));
      await tester.pump();
      expect(await store.read(_originValue), isNull);
      expect(find.text(_email), findsNothing);
      expect(find.text('登录'), findsOneWidget);
    },
  );
}

MockClient _cloudClient(Future<http.Response> Function(http.Request) handler) =>
    MockClient((request) async {
      if (request.url.path == '/v0/billing/account') {
        return _json({
          'status': 'none',
          'plan': null,
          'entitlements': <String>[],
        });
      }
      return handler(request);
    });

Future<void> _pumpSettings(
  WidgetTester tester,
  CloudSessionStore store,
  MockClient client, {
  CloudSyncState syncState = const CloudSyncState(),
  AppSettingsStore? settingsStore,
  List<Override> overrides = const [],
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    skillsManagerTestApp(
      browserRepository: FakeSkillBrowserRepository(),
      initialLocation: '/settings?section=cloud',
      locale: locale,
      appSettingsStore: settingsStore,
      overrides: [
        cloudSyncRuntimeProvider.overrideWithValue(null),
        cloudSyncStateProvider.overrideWith((ref) => Stream.value(syncState)),
        cloudPlatformSupportedProvider.overrideWithValue(true),
        cloudOriginDefineProvider.overrideWithValue(_origin),
        cloudSessionStoreProvider.overrideWithValue(store),
        cloudHttpClientProvider.overrideWithValue(client),
        cloudDeviceProvider.overrideWithValue(
          () async => CloudDevice(
            name: ' Studio Mac ${'🍎' * 64} ',
            platform: CloudDevicePlatform.macos,
          ),
        ),
        ...overrides,
      ],
    ),
  );
  await tester.pumpAndSettle();
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
