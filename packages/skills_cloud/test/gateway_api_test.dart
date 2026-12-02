import 'dart:io';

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
        (reply as GatewaySuccess<GatewayCall>).value as GatewayInstant;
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
        {'text': '字' * 5500},
        {'value': Object()},
      ]) {
        expect(
          (await api.call('fixture_echo', input) as GatewayFailure).code,
          GatewayError.invalidInput,
        );
      }
      expect(service.requests, isEmpty);
      final atLimit = 'x' * (16 * 1024 - '{"text":""}'.length);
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

  test(
    'upload, submit, read and stream output with the expected credentials',
    () async {
      const jobId = 'job_00000000-0000-4000-8000-000000000002';
      final signature = 'opaque.${'a' * 43}';
      final url = '$origin/v0/gateway/files/$signature';
      final directory = await Directory.systemTemp.createTemp('t76b-cloud-');
      addTearDown(() => directory.delete(recursive: true));
      final bytes = [137, 80, 78, 71, 13, 10, 26, 10];
      final source = await File('${directory.path}/input.png')
          .writeAsBytes(bytes);
      service.gatewayTools['fixture_job'] = (_, input) {
        expect(
          input['uploadId'],
          'upload_00000000-0000-4000-8000-000000000001',
        );
        return (202, {'jobId': jobId, 'status': 'queued', 'credits': 2});
      };
      service.gatewayJobTools.add('fixture_job');
      service.gatewayJobs[jobId] = () => {
        'jobId': jobId,
        'tool': 'fixture_job',
        'status': 'succeeded',
        'credits': 2,
        'createdAt': '2026-12-03T00:00:00Z',
        'files': [
          {'url': url, 'contentType': 'image/png', 'bytes': bytes.length},
        ],
      };
      service.gatewayFiles[signature] = (
        contentType: 'image/png',
        bytes: bytes,
      );
      service.beforeRequest = (request) async {
        expect(request.followRedirects, isFalse);
        expect(
          request.headers['authorization'],
          request.url.path.contains('/files/') ? isNull : 'Bearer $token',
        );
      };

      final upload = await api.upload(source, 'image/png', bytes.length);
      final uploadId = (upload as GatewaySuccess<String>).value;
      expect(service.gatewayUploads.single, bytes);
      final submitted = await api.call('fixture_job', {'uploadId': uploadId});
      final submission =
          (submitted as GatewaySuccess<GatewayCall>).value as GatewaySubmission;
      expect(submission.jobId, jobId);
      expect(submission.status, 'queued');
      expect(submission.credits, 2);
      final result = await api.readJob(jobId) as GatewaySuccess<GatewayJob>;
      final file = result.value.files.single;
      final target = File('${directory.path}/out.png');
      final handle = await target.open(mode: FileMode.write);
      try {
        expect(
          await api.downloadOutput(file, handle),
          isA<GatewaySuccess<void>>(),
        );
        for (final badUrl in [
          Uri.parse(
            url.replaceFirst('gateway.example.test', 'different.example.test'),
          ),
          Uri.parse('$url?token=extra'),
        ]) {
          expect(
            await api.downloadOutput((
              url: badUrl,
              contentType: file.contentType,
              bytes: file.bytes,
            ), handle),
            isA<GatewayFailure<void>>(),
          );
        }
      } finally {
        await handle.close();
      }
      expect(await target.readAsBytes(), bytes);
      expect(
        service.requests.where((r) => r.path.contains('/files/')),
        hasLength(1),
      );
      expect(
        (await api.readJob(
          'job_00000000-0000-4000-8000-000000000099',
        ) as GatewayFailure).code,
        GatewayError.jobNotFound,
      );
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
    (429, 'tooManyJobs', GatewayError.tooManyJobs),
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
