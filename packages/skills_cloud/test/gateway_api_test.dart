import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:test/test.dart';

void main() {
  final origin = CloudServiceOrigin.parse('https://gateway.example.test');
  late FakeCloudService service;
  late InMemoryCloudSessionStore sessions;
  late GatewayApi api;
  late String token;

  setUp(() async {
    service = FakeCloudService();
    addTearDown(service.client.close);
    token = service.session('fixture');
    sessions = InMemoryCloudSessionStore();
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    api = GatewayApi(
      CloudApi(client: service.client, origin: origin, sessions: sessions),
    );
    service.gatewayTools['fixture_echo'] = (action, input) =>
        (200, {'credits': 1, if (action == 'call') 'result': input['text']});
  });

  test('lists, quotes and calls using the same header-only session', () async {
    service.beforeRequest = (request) async {
      expect(request.headers['authorization'], 'Bearer $token');
      expect(request.followRedirects, isFalse);
      expect(request.url.query, isEmpty);
    };
    final catalog =
        (await api.listTools() as GatewaySuccess<List<GatewayTool>>).value;
    expect(catalog.single.name, 'fixture_echo');
    expect(catalog.single.inputSchema, {'type': 'object'});
    expect(catalog.single.priceRule, {'kind': 'fixed', 'credits': 1});
    expect(
      (await api.quote('fixture_echo', {}) as GatewaySuccess<int>).value,
      1,
    );
    const nested = {
      'opaque': [5, true, null],
    };
    final reply = await api.call('fixture_echo', {'text': nested});
    final result =
        (reply as GatewaySuccess<({Object? result, int credits})>).value;
    expect(result.result, nested);
    expect(result.credits, 1);
    expect(service.requests.map((r) => r.path), [
      '/v0/gateway/tools',
      '/v0/gateway/tools/fixture_echo/quote',
      '/v0/gateway/tools/fixture_echo/call',
    ]);
  });

  test('rejects a missing session and clears a rejected session', () async {
    await sessions.delete(origin);
    expect(
      await api.listTools(),
      isA<GatewayFailure>().having(
        (r) => r.code,
        'code',
        GatewayError.signInRequired,
      ),
    );
    expect(service.requests, isEmpty);
    await sessions.write(
      StoredCloudSession(origin: origin, token: 'rejected-fixture'),
    );
    expect(
      await api.listTools(),
      isA<GatewayFailure>().having(
        (r) => r.code,
        'code',
        GatewayError.signInRequired,
      ),
    );
    expect(await sessions.read(origin), isNull);
  });

  test(
    'rejects invalid names and invalid or oversized JSON before sending',
    () async {
      expect(
        (await api.quote('fixture_echo\n', {}) as GatewayFailure).code,
        GatewayError.toolNotFound,
      );
      for (final input in [
        [],
        {'text': '字' * 22000},
        {'value': Object()},
      ]) {
        expect(
          (await api.call('fixture_echo', input) as GatewayFailure).code,
          GatewayError.invalidInput,
        );
      }
      expect(service.requests, isEmpty);
      final atLimit = 'x' * (64 * 1024 - '{"text":""}'.length);
      expect(
        await api.quote('fixture_echo', {'text': atLimit}),
        isA<GatewaySuccess<int>>(),
      );
      expect(
        (await api.quote('fixture_echo', {
          'text': '${atLimit}x',
        }) as GatewayFailure).code,
        GatewayError.invalidInput,
      );
      expect(service.requests, hasLength(1));
    },
  );

  test('maps the actual Worker missing-tool error', () async {
    expect(
      (await api.call('missing', {}) as GatewayFailure).code,
      GatewayError.toolNotFound,
    );
  });

  for (final (status, code, expected) in [
    (400, 'invalidInput', GatewayError.invalidInput),
    (402, 'insufficientCredits', GatewayError.insufficientCredits),
    (403, 'notAllowed', GatewayError.notAllowed),
    (403, 'spendingLimitReached', GatewayError.spendingLimitReached),
    (404, 'toolNotFound', GatewayError.toolNotFound),
    (404, 'jobNotFound', GatewayError.jobNotFound),
    (409, 'tooManyJobs', GatewayError.tooManyJobs),
    (429, 'rateLimited', GatewayError.rateLimited),
    (502, 'toolUnavailable', GatewayError.toolUnavailable),
    (503, 'toolFailed', GatewayError.toolFailed),
    (503, 'arbitrary-provider-text', GatewayError.unavailable),
  ]) {
    test('maps HTTP $status $code', () async {
      service.gatewayTools['fixture_echo'] = (_, _) =>
          (status, {'error': code});
      final result = await api.call('fixture_echo', {});
      expect((result as GatewayFailure).code, expected);
      expect((await sessions.read(origin))?.token, token);
      expect(service.requests, hasLength(1));
    });
  }
}
