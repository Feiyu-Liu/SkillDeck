import 'dart:io';

import 'package:crypto/crypto.dart';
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
