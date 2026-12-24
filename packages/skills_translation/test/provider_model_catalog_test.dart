import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skills_translation/skills_translation.dart';
import 'package:test/test.dart';

void main() {
  group('OpenAI-compatible', () {
    test('sends the key and sorts names without blanks or repeats', () async {
      final server = await _ModelServer.start(
        (request) => _json(request, {
          'object': 'list',
          'data': [
            {'id': 'zeta'},
            {'id': 'Beta'},
            {'id': ' alpha '},
            {'id': 'zeta'},
            {'id': ''},
            {'id': 7},
            'not-an-object',
          ],
        }),
      );

      final outcome =
          await ProviderModelCatalog.openAICompatible(
            apiBaseUri: server.apiBaseUri,
            apiKey: ' test-key ',
          ).list();

      expect(_models(outcome), ['alpha', 'Beta', 'zeta']);
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.toString(), '/v1/models');
      expect(request.headers['authorization'], 'Bearer test-key');
      expect(request.headers['x-api-key'], isNull);
    });

    test(
      'omits authorization without a key and accepts a bare array',
      () async {
        final server = await _ModelServer.start(
          (request) => _json(request, [
            {'id': 'local-model'},
          ]),
        );

        final outcome =
            await ProviderModelCatalog.openAICompatible(
              apiBaseUri: Uri.parse('${server.apiBaseUri}/'),
              apiKey: ' ',
            ).list();

        expect(_models(outcome), ['local-model']);
        expect(server.requests.single.uri.path, '/v1/models');
        expect(server.requests.single.headers['authorization'], isNull);
      },
    );

    test('reports an empty list as a list', () async {
      final server = await _ModelServer.start(
        (request) => _json(request, {'data': <Object?>[]}),
      );

      expect(_models(await _openAI(server).list()), isEmpty);
    });
  });

  group('Anthropic', () {
    test('reads every page in the order the service lists them', () async {
      final server = await _ModelServer.start((request) {
        final after = request.uri.queryParameters['after_id'];
        return _json(request, switch (after) {
          null => {
            'data': [
              {'id': 'claude-new'},
              {'id': 'claude-mid'},
            ],
            'has_more': true,
            'last_id': 'claude-mid',
          },
          'claude-mid' => {
            'data': [
              {'id': 'claude-a-old'},
            ],
            'has_more': false,
            'last_id': 'claude-a-old',
          },
          _ => throw StateError('Unexpected cursor: $after'),
        });
      });

      final outcome =
          await ProviderModelCatalog.anthropic(
            apiBaseUri: server.apiBaseUri,
            apiKey: 'anthropic-key',
          ).list();

      expect(_models(outcome), ['claude-new', 'claude-mid', 'claude-a-old']);
      expect(server.requests, hasLength(2));
      for (final request in server.requests) {
        expect(request.uri.path, '/v1/models');
        expect(request.uri.queryParameters['limit'], '1000');
        expect(request.headers['x-api-key'], 'anthropic-key');
        expect(request.headers['anthropic-version'], '2023-06-01');
        expect(request.headers['authorization'], isNull);
      }
    });

    test('stops when the service repeats its cursor', () async {
      final server = await _ModelServer.start(
        (request) => _json(request, {
          'data': [
            {'id': 'claude'},
          ],
          'has_more': true,
          'last_id': 'claude',
        }),
      );

      final outcome =
          await ProviderModelCatalog.anthropic(
            apiBaseUri: server.apiBaseUri,
            apiKey: 'anthropic-key',
          ).list();

      expect(_models(outcome), ['claude']);
      expect(server.requests, hasLength(2));
    });

    test('requires a key', () {
      expect(
        () => ProviderModelCatalog.anthropic(apiKey: ' '),
        throwsArgumentError,
      );
    });
  });

  for (final (status, code) in [
    (400, TranslationFailureCode.requestRejected),
    (401, TranslationFailureCode.authenticationFailed),
    (403, TranslationFailureCode.accessDenied),
    (429, TranslationFailureCode.rateLimited),
    (500, TranslationFailureCode.providerUnavailable),
    (503, TranslationFailureCode.providerUnavailable),
  ]) {
    test('maps HTTP $status to ${code.name} after one request', () async {
      final server = await _ModelServer.start(
        (request) => _json(request, {'error': 'secret detail'}, status: status),
      );

      final outcome = await _openAI(server).list();

      expect(
        outcome,
        isA<ProviderModelListFailure>().having((it) => it.code, 'code', code),
      );
      expect(server.requests, hasLength(1));
    });
  }

  for (final status in [404, 405, 501]) {
    test('treats HTTP $status as a service without a model list', () async {
      final server = await _ModelServer.start(
        (request) => _json(request, {'error': 'none'}, status: status),
      );

      expect(await _openAI(server).list(), isA<ProviderModelListUnsupported>());
    });
  }

  for (final (name, type, body) in [
    ('a web page', ContentType.html, '<html>Sign in</html>'),
    ('malformed JSON', ContentType.json, '{"data": ['),
    ('unrelated JSON', ContentType.json, '{"status": "ok"}'),
  ]) {
    test('treats $name as a service without a model list', () async {
      final server = await _ModelServer.start((request) async {
        request.response
          ..headers.contentType = type
          ..write(body);
        await request.response.close();
      });

      expect(await _openAI(server).list(), isA<ProviderModelListUnsupported>());
    });
  }

  test('never follows a redirect with the key', () async {
    final other = await _ModelServer.start(
      (request) => _json(request, {'data': <Object?>[]}),
    );
    final server = await _ModelServer.start((request) async {
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', '${other.apiBaseUri}/models');
      await request.response.close();
    });

    final outcome =
        await ProviderModelCatalog.anthropic(
          apiBaseUri: server.apiBaseUri,
          apiKey: 'anthropic-key',
        ).list();

    expect(outcome, isA<ProviderModelListFailure>());
    expect(other.requests, isEmpty);
  });

  test('gives up when the service does not answer in time', () async {
    final release = Completer<void>();
    final server = await _ModelServer.start((request) async {
      await release.future;
      await request.response.close();
    });
    addTearDown(release.complete);

    final outcome = await _openAI(
      server,
    ).list(timeout: const Duration(milliseconds: 100));

    expect(
      outcome,
      isA<ProviderModelListFailure>().having(
        (it) => it.code,
        'code',
        TranslationFailureCode.timedOut,
      ),
    );
  });

  test('reports an unreachable service', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    final outcome =
        await ProviderModelCatalog.openAICompatible(
          apiBaseUri: Uri.parse('http://127.0.0.1:$port/v1'),
          apiKey: 'test-key',
        ).list();

    expect(
      outcome,
      isA<ProviderModelListFailure>().having(
        (it) => it.code,
        'code',
        TranslationFailureCode.networkUnavailable,
      ),
    );
  });

  test('rejects an endpoint that carries credentials', () {
    expect(
      () => ProviderModelCatalog.openAICompatible(
        apiBaseUri: Uri.parse('https://user:pass@example.test/v1'),
      ),
      throwsArgumentError,
    );
  });
}

ProviderModelCatalog _openAI(_ModelServer server) =>
    ProviderModelCatalog.openAICompatible(
      apiBaseUri: server.apiBaseUri,
      apiKey: 'test-key',
    );

List<String> _models(ProviderModelListOutcome outcome) =>
    (outcome as ProviderModelList).modelIdentifiers;

Future<void> _json(
  HttpRequest request,
  Object? body, {
  int status = HttpStatus.ok,
}) async {
  request.response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(jsonEncode(body));
  await request.response.close();
}

final class _SeenRequest {
  _SeenRequest(HttpRequest request)
    : method = request.method,
      uri = request.uri,
      headers = {
        for (final name in const [
          'authorization',
          'x-api-key',
          'anthropic-version',
        ])
          name: request.headers.value(name),
      };

  final String method;
  final Uri uri;
  final Map<String, String?> headers;
}

final class _ModelServer {
  _ModelServer._(this._server);

  final HttpServer _server;
  final requests = <_SeenRequest>[];

  Uri get apiBaseUri => Uri.parse('http://127.0.0.1:${_server.port}/v1');

  static Future<_ModelServer> start(
    Future<void> Function(HttpRequest request) handler,
  ) async {
    final result = _ModelServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    result._server.listen((request) {
      result.requests.add(_SeenRequest(request));
      unawaited(handler(request).catchError((Object _) {}));
    });
    addTearDown(() => result._server.close(force: true));
    return result;
  }
}
