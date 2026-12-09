import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:skills_manager/features/cloud/data/windows_cloud_client.dart';

void main() {
  const inactivity = Duration(milliseconds: 350);
  late HttpServer server;
  late Uri url;
  late WindowsCloudClient client;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = Uri.http('127.0.0.1:${server.port}', '/cloud');
    client = WindowsCloudClient(HttpClient(), responseInactivity: inactivity);
    addTearDown(() async {
      client.close();
      await server.close(force: true);
    });
  });

  for (final sendHeaders in [false, true]) {
    test(
      'stalled response ${sendHeaders ? 'body' : 'headers'} closes socket',
      () async {
        final disconnected = Completer<void>();
        server.listen((request) async {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          addTearDown(socket.destroy);
          socket.listen(
            (_) {},
            onDone: disconnected.complete,
            onError: (Object _) => disconnected.complete(),
            cancelOnError: true,
          );
          if (sendHeaders) {
            socket.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nx');
            await socket.flush();
          }
        });

        await expectLater(
          client.get(url, headers: {'authorization': 'Bearer test-fixture'}),
          throwsA(
            isA<http.ClientException>()
                .having((error) => error.uri, 'uri', isNull)
                .having(
                  (error) => error.message,
                  'message',
                  'HTTP response timed out.',
                ),
          ),
        );
        await disconnected.future;
      },
      timeout: const Timeout(Duration(seconds: 5)),
    );
  }

  test('allows slow uploads and responses with regular chunks', () async {
    const gap = Duration(milliseconds: 100);
    server.listen((request) async {
      final received = <int>[];
      await for (final chunk in request) {
        received.addAll(chunk);
      }
      expect(received, [1, 2]);
      final response = request.response
        ..contentLength = 6
        ..bufferOutput = false;
      for (var i = 0; i < 6; i++) {
        response.write('x');
        await response.flush();
        if (i < 5) await Future<void>.delayed(gap);
      }
      await response.close();
    });

    final request = http.StreamedRequest('POST', url)..contentLength = 2;
    final response = client.send(request).then(http.Response.fromStream);
    request.sink.add([1]);
    await Future<void>.delayed(inactivity + gap);
    request.sink.add([2]);
    await request.sink.close();
    expect((await response).body, 'xxxxxx');
  }, timeout: const Timeout(Duration(seconds: 5)));
}
