import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/data/windows_system_proxy.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

const _fixtureBearer = 'qualification-fixture-bearer';
const _fixtureCode = 'qualification-fixture-device-code';
const _packType = 'application/x-git-packed-objects';
const _packBase = '/v0/lineages/qualification/generations/1/packs';
const _syncPath = '/v0/sync';
const _deadline = Duration(seconds: 10);

final _network = isA<ApiUnavailable>().having(
  (failure) => failure.code,
  'code',
  CloudFailureCode.network,
);
final _protocol = isA<ApiUnavailable>().having(
  (failure) => failure.code,
  'code',
  CloudFailureCode.protocol,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final status in [302, 307]) {
    testWidgets('returns the cross-origin $status without forwarding', (
      _,
    ) async {
      var targetRequests = 0;
      final target = await _serve((request) async {
        targetRequests++;
        await request.response.close();
      });
      final location = _loopback(target.port).resolve('/redirect-target');
      final received = <({String? authorization, String body})>[];
      final source = await _serve((request) async {
        received.add((
          authorization: request.headers.value(HttpHeaders.authorizationHeader),
          body: await utf8.decoder.bind(request).join(),
        ));
        request.response
          ..statusCode = status
          ..headers.set(HttpHeaders.locationHeader, location.toString())
          ..write('redirect');
        await request.response.close();
      });
      final fixture = await _cloud(_loopback(source.port));
      final response = await fixture.client
          .post(
            fixture.uri.resolve('/redirect-source'),
            headers: {'authorization': 'Bearer $_fixtureBearer'},
            body: jsonEncode({'device_code': _fixtureCode}),
          )
          .timeout(_deadline);
      expect(response.statusCode, status);
      expect(response.headers['location'], location.toString());
      expect(response.body, 'redirect');
      expect(received, hasLength(1));
      expect(received.single.authorization == 'Bearer $_fixtureBearer', isTrue);
      expect(
        jsonDecode(received.single.body)['device_code'] == _fixtureCode,
        isTrue,
      );
      expect(targetRequests, 0);
    });
  }

  testWidgets('streams a maximum-size Revision Pack both ways', (_) async {
    final source = await _packFile(await _scratch());
    final digest = PackDigest(
      (await sha256.bind(source.openRead()).single).toString(),
    );
    final received = <(String, String)>[];
    final server = await _serve((request) async {
      received.add((request.method, request.uri.path));
      final reply = request.response;
      if (request.method == 'PUT') {
        expect(request.contentLength, CloudApi.maxPackBytes);
        expect(request.headers.value(HttpHeaders.contentTypeHeader), _packType);
        var bytes = 0;
        var chunks = 0;
        final uploaded = await sha256
            .bind(
              request.map((chunk) {
                bytes += chunk.length;
                chunks++;
                return chunk;
              }),
            )
            .single;
        expect(bytes, CloudApi.maxPackBytes);
        expect(chunks, greaterThan(1));
        expect(uploaded.toString(), digest.value);
        reply
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'sha256': uploaded.toString(), 'commits': 1}));
      } else {
        reply.headers
          ..contentLength = CloudApi.maxPackBytes
          ..set(HttpHeaders.contentTypeHeader, _packType);
        await reply.addStream(source.openRead());
      }
      await reply.close();
    });
    final fixture = await _cloud(_loopback(server.port));
    final upload = await _upload(
      fixture.api,
      source,
      digest,
    ).timeout(_deadline);
    expect(upload, isA<CloudApiSuccess<PackUploaded>>());
    expect((upload as CloudApiSuccess<PackUploaded>).value.digest, digest);
    final target = File(p.join((await _scratch()).path, 'download.pack'));
    final download = await _download(
      fixture.api,
      target,
      digest,
    ).timeout(_deadline);
    expect(download, isA<CloudApiSuccess<String>>());
    expect(await target.length(), CloudApi.maxPackBytes);
    expect(
      (await sha256.bind(target.openRead()).single).toString(),
      digest.value,
    );
    expect(received, [
      ('PUT', '$_packBase/${digest.value}'),
      ('GET', '$_packBase/${digest.value}'),
    ]);
  });

  testWidgets('aborts an upload after the server reads a partial body', (
    _,
  ) async {
    final scratch = await _scratch();
    final source = await _packFile(scratch);
    final abort = Completer<void>();
    final disconnected = Completer<int>();
    final server = await _serve((request) async {
      var bytes = 0;
      try {
        await for (final chunk in request) {
          bytes += chunk.length;
          if (!abort.isCompleted) abort.complete();
        }
      } on HttpException {
        // The declared body is incomplete when the client disconnects.
      } on SocketException {
        // TCP can also report the disconnect as a reset.
      }
      disconnected.complete(bytes);
    });
    final fixture = await _cloud(_loopback(server.port));
    final digest = PackDigest(
      (await sha256.bind(source.openRead()).single).toString(),
    );
    expect(
      await _upload(
        fixture.api,
        source,
        digest,
        abort.future,
      ).timeout(_deadline),
      _network,
    );
    expect(
      await disconnected.future.timeout(_deadline),
      allOf(greaterThan(0), lessThan(CloudApi.maxPackBytes)),
    );
    expect(await source.length(), CloudApi.maxPackBytes);
    await source.delete();
    expect(await scratch.list().toList(), isEmpty);
  });

  testWidgets('aborts a download after a partial file is written', (_) async {
    final scratch = await _scratch();
    final target = File(p.join(scratch.path, 'download.pack'));
    final disconnected = Completer<void>();
    final prefixSent = Completer<void>();
    final server = await _serve((request) async {
      final socket = await _detach(request, disconnected);
      socket
        ..write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: $_packType\r\n'
          'Content-Length: ${CloudApi.maxPackBytes}\r\n\r\n',
        )
        ..add(Uint8List(128 * 1024));
      await socket.flush();
      prefixSent.complete();
    });
    final fixture = await _cloud(_loopback(server.port));
    final abort = Completer<void>();
    final downloading = _download(
      fixture.api,
      target,
      PackDigest('0' * 64),
      abort.future,
    );
    await prefixSent.future.timeout(_deadline);
    final elapsed = Stopwatch()..start();
    while (await target.length() == 0 && elapsed.elapsed < _deadline) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      await target.length(),
      allOf(greaterThan(0), lessThan(CloudApi.maxPackBytes)),
    );
    abort.complete();
    expect(await downloading.timeout(_deadline), _network);
    await disconnected.future.timeout(_deadline);
    expect(await scratch.list().toList(), isEmpty);
  });

  for (final (description, length, type, body, failure) in [
    (
      'oversized content-length',
      CloudApi.maxPackBytes + 1,
      _packType,
      '',
      _protocol,
    ),
    ('wrong content-length', 8, _packType, 'short', _network),
    ('missing content-length', null, _packType, '0\r\n\r\n', _protocol),
    ('wrong content-type', 0, 'application/octet-stream', '', _protocol),
  ]) {
    testWidgets('rejects a pack with $description', (_) async {
      final disconnected = Completer<void>();
      final server = await _serve((request) async {
        final socket = await _detach(request, disconnected);
        socket.write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: $type\r\n'
          '${length == null ? 'Transfer-Encoding: chunked' : 'Content-Length: $length'}\r\n'
          'Connection: close\r\n\r\n$body',
        );
        await socket.flush();
        if (description == 'wrong content-length') await socket.close();
      });
      final scratch = await _scratch();
      final fixture = await _cloud(_loopback(server.port));
      expect(
        await _download(
          fixture.api,
          File(p.join(scratch.path, 'download.pack')),
          PackDigest('0' * 64),
        ).timeout(_deadline),
        failure,
      );
      expect(await scratch.list().toList(), isEmpty);
    });
  }

  testWidgets('rejects an oversized streamed JSON body', (_) async {
    final server = await _serve((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      response.write('{"state":"on","epoch":1,"padding":"');
      final chunk = List<int>.filled(64 * 1024, 65);
      try {
        await response.addStream(Stream.fromIterable(List.filled(65, chunk)));
        response.write('"}');
        await response.close();
      } on SocketException {
        // The client can disconnect as soon as the JSON body exceeds its limit.
      }
    });
    final fixture = await _cloud(_loopback(server.port));
    expect(await fixture.api.readSyncState().timeout(_deadline), _protocol);
  });

  testWidgets('connection refused maps to a redacted network failure', (
    _,
  ) async {
    final reservation = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final uri = _loopback(reservation.port);
    await reservation.close();
    await _expectNetworkFailure(
      await _cloud(uri),
      (api) => api.readSyncState(),
    );
  });

  testWidgets(
    'caller cancellation before response headers closes the connection',
    (_) async {
      final accepted = Completer<void>();
      final disconnected = Completer<void>();
      final server = await _serve((request) async {
        expect(request.uri.path, _syncPath);
        expect(
          request.headers.value(HttpHeaders.authorizationHeader) ==
              'Bearer $_fixtureBearer',
          isTrue,
        );
        await _detach(request, disconnected);
        accepted.complete();
      });
      final fixture = await _cloud(_loopback(server.port));
      await _expectNetworkFailure(fixture, (api) async {
        final abort = Completer<void>();
        final pending = api.readSyncState(abortTrigger: abort.future);
        await accepted.future.timeout(_deadline);
        final timer = Timer(const Duration(milliseconds: 100), abort.complete);
        try {
          return await pending.timeout(_deadline);
        } finally {
          timer.cancel();
        }
      });
      await disconnected.future.timeout(_deadline);
    },
  );

  for (final sendHeaders in [false, true]) {
    final phase = sendHeaders ? 'body' : 'headers';
    testWidgets(
      'response $phase inactivity closes the connection and maps to network',
      (_) async {
        final disconnected = Completer<void>();
        final server = await _serve((request) async {
          expect(request.uri.path, _syncPath);
          final socket = await _detach(request, disconnected);
          if (sendHeaders) {
            socket.write(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: application/json\r\n'
              'Content-Length: 64\r\n\r\n'
              '{"state":"on",',
            );
            await socket.flush();
          }
        });
        final fixture = await _cloud(
          _loopback(server.port),
          useWindowsTransport: true,
          responseInactivity: const Duration(seconds: 2),
        );
        final elapsed = Stopwatch()..start();
        await _expectNetworkFailure(fixture, (api) => api.readSyncState());
        await disconnected.future.timeout(_deadline);
        expect(elapsed.elapsed, lessThan(_deadline));
      },
      timeout: const Timeout(Duration(seconds: 15)),
    );
  }

  for (final source in ['HTTPS_PROXY', 'WinINet']) {
    testWidgets('Windows transport sends CONNECT via $source', (_) async {
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxy.close);
      final connect = Completer<String>();
      proxy.listen((socket) async {
        addTearDown(socket.destroy);
        final header = StringBuffer();
        await for (final bytes in socket) {
          header.write(ascii.decode(bytes));
          if (header.toString().contains('\r\n\r\n')) {
            connect.complete(header.toString());
            socket.write(
              'HTTP/1.1 502 Bad Gateway\r\n'
              'Content-Length: 0\r\nConnection: close\r\n\r\n',
            );
            await socket.flush();
            await socket.close();
            break;
          }
        }
      });
      final address = '127.0.0.1:${proxy.port}';
      final fixture = await _cloud(
        Uri.https('skilldeck-qualification.invalid'),
        environment: source == 'HTTPS_PROXY'
            ? {'HTTPS_PROXY': 'http://$address'}
            : {},
        settings: source == 'WinINet'
            ? parseWindowsInternetSettings(
                'ProxyEnable REG_DWORD 0x1\nProxyServer REG_SZ https=$address',
              )
            : null,
        useWindowsTransport: true,
      );
      final request = fixture.api.readSyncState();
      final headers = await connect.future.timeout(_deadline);
      expect(
        headers.split('\r\n').first,
        'CONNECT skilldeck-qualification.invalid:443 HTTP/1.1',
      );
      expect(headers.toLowerCase(), isNot(contains('authorization:')));
      expect(await request.timeout(_deadline), _network);
    });
  }

  testWidgets(
    'Windows production client reaches the staging Store index over TLS',
    (_) async {
      final fixture = await _cloud(
        Uri.parse(stagingCloudOrigin),
        useHostProxy: true,
      );
      final response = await fixture.client
          .get(fixture.uri.resolve('/v0/store/index'))
          .timeout(const Duration(seconds: 30));
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], startsWith('application/json'));
      expect(
        jsonDecode(utf8.decode(response.bodyBytes)),
        isA<Map<String, Object?>>(),
      );
    },
    skip:
        !Platform.isWindows ||
        Platform.environment['SKILLDECK_QUALIFY_LIVE'] != '1',
  );
}

typedef _CloudFixture = ({
  Uri uri,
  http.Client client,
  CloudApi api,
  List<String> diagnostics,
});

Future<_CloudFixture> _cloud(
  Uri uri, {
  Map<String, String> environment = const {},
  WindowsInternetSettings? settings,
  bool useWindowsTransport = false,
  bool useHostProxy = false,
  Duration? responseInactivity,
}) async {
  final diagnostics = <String>[];
  final container = ProviderContainer(
    overrides: [
      cloudPlatformSupportedProvider.overrideWithValue(true),
      cloudOriginDefineProvider.overrideWithValue(uri.toString()),
      cloudSessionStoreProvider.overrideWithValue(InMemoryCloudSessionStore()),
      appDiagnosticsProvider.overrideWithValue(
        AppDiagnostics.debug(writer: diagnostics.add),
      ),
      if (!useHostProxy) ...[
        windowsCloudProxyEnvironmentProvider.overrideWithValue(environment),
        windowsCloudProxySettingsProvider.overrideWithValue(settings),
      ],
      if (responseInactivity != null)
        windowsCloudResponseInactivityProvider.overrideWithValue(
          responseInactivity,
        ),
    ],
  );
  addTearDown(container.dispose);
  final origin = container.read(cloudOriginProvider)!;
  final sessions = container.read(cloudSessionStoreProvider);
  if (!useHostProxy) {
    await sessions.write(
      StoredCloudSession(origin: origin, token: _fixtureBearer),
    );
  }
  final client = useWindowsTransport && !Platform.isWindows
      ? container.read(windowsCloudHttpClientProvider)
      : container.read(cloudHttpClientProvider)!;
  return (
    uri: uri,
    client: client,
    api: CloudApi(origin: origin, client: client, sessions: sessions),
    diagnostics: diagnostics,
  );
}

Future<void> _expectNetworkFailure(
  _CloudFixture fixture,
  Future<CloudApiResult<Object?>> Function(CloudApi) operation,
) async {
  final printed = <String>[];
  String? escaped;
  final result = await runZoned(
    () async {
      try {
        return await operation(fixture.api);
      } on Exception catch (error) {
        escaped = error.toString();
        return null;
      }
    },
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => printed.add(line),
    ),
  );
  final uri = fixture.uri;
  final output = [
    result.toString(),
    ?escaped,
    ...fixture.diagnostics,
    ...printed,
  ];
  for (final fragment in [
    uri.resolve(_syncPath).toString(),
    uri.host,
    uri.port.toString(),
    _syncPath,
    _fixtureBearer,
  ]) {
    expect(
      output.any((line) => line.contains(fragment)),
      isFalse,
      reason: 'request data escaped in a failure or diagnostic',
    );
  }
  expect(escaped == null, isTrue, reason: 'an exception escaped CloudApi');
  expect(result, _network);
}

Uri _loopback(int port) => Uri(scheme: 'http', host: '127.0.0.1', port: port);

Future<HttpServer> _serve(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen(handler);
  return server;
}

Future<Socket> _detach(
  HttpRequest request,
  Completer<void> disconnected,
) async {
  final socket = await request.response.detachSocket(writeHeaders: false);
  addTearDown(socket.destroy);
  socket.listen(
    (_) {},
    onDone: disconnected.complete,
    onError: (Object _) => disconnected.complete(),
    cancelOnError: true,
  );
  return socket;
}

Future<Directory> _scratch() async {
  final directory = await Directory.systemTemp.createTemp('cloud-http-');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

Future<File> _packFile(Directory parent) async {
  final file = File(p.join(parent.path, 'source.pack'));
  final chunk = Uint8List.fromList(List.generate(64 * 1024, (i) => i % 251));
  final sink = file.openWrite();
  await sink.addStream(
    Stream.fromIterable(
      List.filled(CloudApi.maxPackBytes ~/ chunk.length, chunk),
    ),
  );
  await sink.close();
  return file;
}

Future<CloudApiResult<PackUploaded>> _upload(
  CloudApi api,
  File file,
  PackDigest digest, [
  Future<void>? abort,
]) => api.uploadPack(
  'qualification',
  generation: 1,
  path: file.path,
  digest: digest,
  effective: '1' * 40,
  upstream: null,
  abortTrigger: abort,
);

Future<CloudApiResult<String>> _download(
  CloudApi api,
  File file,
  PackDigest digest, [
  Future<void>? abort,
]) => api.downloadPack(
  'qualification',
  generation: 1,
  path: file.path,
  digest: digest,
  abortTrigger: abort,
);
