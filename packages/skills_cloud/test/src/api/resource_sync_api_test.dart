import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:test/test.dart';

void main() {
  final origin = CloudServiceOrigin.parse('https://resources.example.test');
  late FakeCloudService service;
  late InMemoryCloudSessionStore sessions;
  late ResourceSyncApi api;
  late Directory scratch;

  setUp(() async {
    service = FakeCloudService();
    sessions = InMemoryCloudSessionStore();
    final token = service.session('first');
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    api = ResourceSyncApi(
      CloudApi(client: service.client, origin: origin, sessions: sessions),
    );
    scratch = await Directory.systemTemp.createTemp('resource-api-');
    addTearDown(() => scratch.delete(recursive: true));
    addTearDown(service.client.close);
    service.beforeRequest = (request) async {
      expect(request.headers['authorization'], 'Bearer $token');
      expect(request.followRedirects, isFalse);
      expect(request.url.queryParameters.values, isNot(contains(token)));
    };
  });

  test(
    'streams a file, puts a CAS record, pages changes and deletes',
    () async {
      final bytes = List.generate(131072, (index) => index % 256);
      final sha = sha256.convert(bytes).toString();
      final file = await File.fromUri(scratch.uri.resolve('upload'))
          .writeAsBytes(bytes);
      expect(success(await api.hasFile(sha)), isFalse);
      success(await api.uploadFile(sha, file, 'image/png', bytes.length));
      expect(success(await api.hasFile(sha)), isTrue);
      final fileValue = {
        'sha256': sha,
        'size': bytes.length,
        'contentType': 'image/png',
        'fileName': 'fixture.png',
      };
      final record = ResourceSyncRecord(
        id: 'logo',
        version: 0,
        updatedAt: DateTime.utc(2026),
        kind: 'logo',
        name: 'Fixture',
        value: fileValue,
      );
      final stored = success(await api.put(record, null));
      expect(stored.version, 1);
      expect(record.sameContent(stored), isTrue);
      final page = success(await api.changes(null));
      expect(page.changes.single.id, 'logo');
      expect(page.more, isFalse);
      final target = File.fromUri(scratch.uri.resolve('download'));
      success(await api.downloadFile(sha, target, bytes.length));
      expect(await target.readAsBytes(), bytes);
      final stale = await api.delete(record.id, 0) as ResourceSyncFailure<void>;
      expect(stale.code, ResourceSyncError.staleVersion);
      expect(stale.current?.version, 1);
      success(await api.delete(record.id, 1));
      success(await api.delete(record.id, 1));
      final delta = success(await api.changes(page.nextCursor));
      expect(delta.changes.single.deleted, isTrue);
      expect(delta.changes.single.version, 2);
      service.expireResourceCursors('first');
      expect(
        (await api.changes(page.nextCursor) as ResourceSyncFailure).code,
        ResourceSyncError.cursorExpired,
      );
      expect(success(await api.changes(null)).changes, isEmpty);
    },
  );

  test('corrupt bytes fail closed and do not leave a destination', () async {
    final target = File.fromUri(scratch.uri.resolve('corrupt'));
    final sha = sha256.convert([1, 2, 3]).toString();
    final client = MockClient(
      (_) async =>
          http.Response.bytes([1, 2, 4], 200, headers: {'content-length': '3'}),
    );
    addTearDown(client.close);
    final corrupt = ResourceSyncApi(
      CloudApi(client: client, origin: origin, sessions: sessions),
    );
    expect(
      (await corrupt.downloadFile(sha, target, 3) as ResourceSyncFailure).code,
      ResourceSyncError.digestMismatch,
    );
    expect(await target.exists(), isFalse);
  });

  for (final stalled in [false, true]) {
    test(
      'upload ${stalled ? 'times out on a stall' : 'can exceed the former total deadline'}',
      () async {
        final bytes = List<int>.filled(512 * 1024, 37);
        final sha = sha256.convert(bytes).toString();
        final file = await File.fromUri(scratch.uri.resolve('upload'))
            .writeAsBytes(bytes);
        final clock = FakeAsync();
        var received = 0;
        final producerClosed = Completer<void>();
        final client = _StreamClient((request) async {
          await for (final chunk in request.finalize()) {
            received += chunk.length;
            clock.elapse(Duration(seconds: stalled ? 41 : 30));
            if (stalled) {
              await (request as http.Abortable).abortTrigger;
              break;
            }
          }
          producerClosed.complete();
          return http.StreamedResponse(const Stream.empty(), 201);
        });
        final transfer = ResourceSyncApi(
          CloudApi(client: client, origin: origin, sessions: sessions),
        );
        final result = await _withTransferClock(
          clock,
          () => transfer.uploadFile(sha, file, 'image/png', bytes.length),
        );
        await producerClosed.future.timeout(const Duration(seconds: 5));
        if (stalled) {
          expect(
            (result as ResourceSyncFailure).code,
            ResourceSyncError.unavailable,
          );
          expect(received, lessThan(bytes.length));
        } else {
          expect(result, isA<ResourceSyncSuccess<void>>());
          expect(received, bytes.length);
          expect(clock.elapsed, greaterThan(const Duration(seconds: 180)));
        }
      },
      timeout: const Timeout(Duration(seconds: 8)),
    );

    test(
      'download ${stalled ? 'times out and removes the partial file' : 'can exceed the former total deadline'}',
      () async {
        final target = File.fromUri(scratch.uri.resolve('download'));
        final bytes = List.generate(8, (i) => i);
        final sha = sha256.convert(bytes).toString();
        final clock = FakeAsync();
        Stream<List<int>> chunks() async* {
          for (final byte in bytes) {
            clock.elapse(Duration(seconds: stalled && byte == 1 ? 41 : 30));
            yield [byte];
          }
        }

        final client = _StreamClient(
          (_) async =>
              http.StreamedResponse(chunks(), 200, contentLength: bytes.length),
        );
        final transfer = ResourceSyncApi(
          CloudApi(client: client, origin: origin, sessions: sessions),
        );
        final result = await _withTransferClock(
          clock,
          () => transfer.downloadFile(sha, target, bytes.length),
        );
        if (stalled) {
          expect(
            (result as ResourceSyncFailure).code,
            ResourceSyncError.unavailable,
          );
          expect(await target.exists(), isFalse);
        } else {
          expect(result, isA<ResourceSyncSuccess<void>>());
          expect(await target.readAsBytes(), bytes);
          expect(clock.elapsed, greaterThan(const Duration(seconds: 180)));
        }
      },
      timeout: const Timeout(Duration(seconds: 8)),
    );
  }

  test('maps every response code and redacts raw messages', () async {
    for (final error in ResourceSyncError.values) {
      await sessions.write(
        StoredCloudSession(origin: origin, token: "fixture-token"),
      );
      final (status, code) = switch (error) {
        ResourceSyncError.signInRequired => (401, 'unauthorized'),
        ResourceSyncError.rateLimited => (429, 'rate_limited'),
        ResourceSyncError.unavailable => (503, 'server_error'),
        ResourceSyncError.quotaExceeded ||
        ResourceSyncError.storageLimitReached => (403, error.name),
        ResourceSyncError.staleVersion ||
        ResourceSyncError.fileMissing => (409, error.name),
        ResourceSyncError.cursorExpired => (410, error.name),
        ResourceSyncError.fileTooLarge => (413, error.name),
        _ => (400, error.name),
      };
      final client = MockClient(
        (_) async => http.Response(
          '{"error":"$code","current":null,"detail":"sensitive payload"}',
          status,
          headers: {'retry-after': '15'},
        ),
      );
      final rejected = ResourceSyncApi(
        CloudApi(client: client, origin: origin, sessions: sessions),
      );
      final result = await rejected.changes(null) as ResourceSyncFailure;
      expect(result.code, error);
      expect(result.toString(), isNot(contains('sensitive payload')));
      if (status == 429) expect(result.retryAfter, const Duration(seconds: 15));
      client.close();
    }
    await sessions.delete(origin);
    final count = service.requests.length;
    expect(
      (await api.changes(null) as ResourceSyncFailure).code,
      ResourceSyncError.signInRequired,
    );
    expect(service.requests.length, count);
  });
}

T success<T>(ResourceSyncResult<T> result) =>
    (result as ResourceSyncSuccess<T>).value;

// Use virtual deadlines with real streaming file I/O.
Future<T> _withTransferClock<T>(FakeAsync clock, Future<T> Function() run) =>
    runZoned(
      run,
      zoneSpecification: ZoneSpecification(
        createTimer: (_, _, zone, duration, callback) =>
            clock.run((_) => Timer(duration, zone.bindCallback(callback))),
      ),
    );

final class _StreamClient extends http.BaseClient {
  _StreamClient(this.respond);
  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      respond(request);
}
