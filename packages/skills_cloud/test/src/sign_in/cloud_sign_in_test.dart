import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:test/test.dart';

import '../../support/fake_cloud_service.dart';

void main() {
  late InMemoryCloudSessionStore store;
  late CloudSignIn client;
  late String state;
  late String challenge;
  late List<http.Request> requests;
  http.Response? failure;
  String? failingPath;
  String? handoff;

  setUp(() {
    store = InMemoryCloudSessionStore();
    requests = [];
    state = '';
    challenge = '';
    failure = null;
    failingPath = null;
    handoff = null;
    client = CloudSignIn(
      origin: origin,
      store: store,
      client: MockClient((r) async {
        requests.add(r);
        if (r.url.path == failingPath) return failure!;
        switch (r.url.path) {
          case '/app/sign-in/start':
            final fields = jsonDecode(r.body) as Map;
            state = fields['state'] as String;
            challenge = fields['code_challenge'] as String;
            expect(fields['code_challenge_method'], 'S256');
            expect(fields['client_id'], CloudSignIn.clientId);
            return jsonResponse({'attempt_id': 'attempt', 'expires_in': 600});
          case '/app/sign-in/send':
            expect(jsonDecode(r.body), {
              'attempt_id': 'attempt',
              'email': accountEmail,
            });
            return jsonResponse({'sent': true});
          case '/app/sign-in/verify':
            expect(jsonDecode(r.body), {
              'attempt_id': 'attempt',
              'email': accountEmail,
              'otp': '123456',
            });
            return jsonResponse({'state': state, 'code': 'single-use'});
          case '/app/token':
            expect(r.bodyFields['code'], 'single-use');
            final verifier = r.bodyFields['code_verifier']!;
            expect(
              base64Url
                  .encode(sha256.convert(ascii.encode(verifier)).bytes)
                  .replaceAll('=', ''),
              challenge,
            );
            return jsonResponse(tokenBody);
          case '/api/auth/get-session':
            return jsonResponse(sessionBody);
          case '/v0/billing/account':
            return jsonResponse({
              'plan': 'free',
              'status': 'active',
              'entitlements': [],
            });
          case '/app/store/handoff':
            expect(r.headers['authorization'], 'Bearer $sessionToken');
            expect(jsonDecode(r.body), {'return_path': '/zh/skills?view=app'});
            return jsonResponse({
              'handoff_url':
                  handoff ?? '$origin/app/store/handoff?code=handoff',
              'expires_in': 60,
            });
        }
        fail('Unexpected path');
      }),
    );
  });
  Future<EmailSignInAttempt> start() async => ((await client.startEmailSignIn(
    device,
  )) as EmailSignInSuccess<EmailSignInAttempt>).value;

  test('Windows uses the Windows platform in the sign-in request', () async {
    final name = '🪟' * CloudDevice.maxNameLength;
    final result = await client.startEmailSignIn(
      CloudDevice(
        name: '  ${name}extra  ',
        platform: CloudDevicePlatform.windows,
      ),
    );
    expect(result, isA<EmailSignInSuccess<EmailSignInAttempt>>());
    expect(
      jsonDecode(requests.single.body),
      containsPair('device_platform', 'windows'),
    );
    expect(jsonDecode(requests.single.body), containsPair('device_name', name));
  });

  test('send and resend use one attempt, verify exchanges PKCE and stores the session', () async {
    final attempt = await start();
    for (var i = 0; i < 2; i++) {
      expect(
        await client.sendEmailCode(attempt, accountEmail),
        isA<EmailSignInSuccess<void>>(),
      );
    }
    expect(
      await client.verifyEmailCode(attempt, accountEmail, '123456'),
      isA<EmailSignInSuccess<CloudSignInSucceeded>>(),
    );
    expect((await store.read(origin))?.token, sessionToken);
  });
  test('mismatched state never exchanges an authorization code', () async {
    final attempt = await start();
    state = 'different';
    expect(
      (await client.verifyEmailCode(
        attempt,
        accountEmail,
        '123456',
      ) as EmailSignInFailure).reason,
      EmailSignInError.protocol,
    );
    expect(requests.where((r) => r.url.path == '/app/token'), isEmpty);
    expect(await store.read(origin), isNull);
  });
  for (final (wire, status, expected) in [
    ('invalid_email', 400, EmailSignInError.invalidEmail),
    ('wrong_code', 400, EmailSignInError.wrongCode),
    ('code_expired', 400, EmailSignInError.codeExpired),
    ('attempt_expired', 400, EmailSignInError.attemptExpired),
    ('too_many_attempts', 403, EmailSignInError.tooManyAttempts),
    ('throttled', 429, EmailSignInError.throttled),
    ('invalid_request', 400, EmailSignInError.invalidRequest),
    ('server_error', 503, EmailSignInError.server),
    ('unauthorized', 401, EmailSignInError.unauthorized),
  ]) {
    test('maps $wire without exposing service text', () async {
      failingPath = '/app/sign-in/start';
      failure = http.Response(
        jsonEncode({'error': wire}),
        status,
        headers: {'retry-after': '42'},
      );
      final result =
          await client.startEmailSignIn(device) as EmailSignInFailure;
      expect(result.reason, expected);
      expect(
        result.retryAfter,
        expected == EmailSignInError.throttled
            ? const Duration(seconds: 42)
            : null,
      );
    });
  }
  test('each handoff sends bearer only to the service and returns the one-time URL', () async {
    await store.write(StoredCloudSession(origin: origin, token: sessionToken));
    for (final code in ['first', 'second']) {
      handoff = '$origin/app/store/handoff?code=$code';
      final result = await client.storeHandoff(
        '/zh/skills?view=app',
      ) as EmailSignInSuccess<Uri>;
      expect(result.value.toString(), handoff);
      expect(result.value.toString(), isNot(contains(sessionToken)));
    }
    expect(requests, hasLength(2));
    for (final bad in [
      'https://other.invalid/app/store/handoff?code=x',
      '$origin/app/store/handoff?code=$sessionToken',
      '$origin/skills?code=x',
      '$origin/app/store/handoff?code=x&next=x',
    ]) {
      handoff = bad;
      expect(
        await client.storeHandoff('/zh/skills?view=app'),
        isA<EmailSignInFailure>(),
      );
    }
  });
}
