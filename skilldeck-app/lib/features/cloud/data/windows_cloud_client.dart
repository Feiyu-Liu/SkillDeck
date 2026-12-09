import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Applies response inactivity limits to the Windows dart:io transport.
final class WindowsCloudClient extends http.BaseClient {
  WindowsCloudClient(this._client, {required this.responseInactivity});

  final HttpClient _client;
  final Duration responseInactivity;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request.finalize();
    final outgoing = await _client.openUrl(request.method, request.url);
    outgoing.done.ignore();
    final aborted = http.RequestAbortedException();
    final timedOut = http.ClientException('HTTP response timed out.');
    var abortRequested = false;
    void Function()? abort = () => outgoing.abort(aborted);
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger.then((_) {
          abortRequested = true;
          abort?.call();
        }),
      );
    }

    try {
      outgoing
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects
        ..contentLength = request.contentLength ?? -1
        ..persistentConnection = request.persistentConnection;
      request.headers.forEach(outgoing.headers.set);
      await outgoing.addStream(body);

      final incoming = await outgoing.close().timeout(
        responseInactivity,
        onTimeout: () {
          outgoing.abort(timedOut);
          throw timedOut;
        },
      );
      if (abortRequested) {
        await incoming.listen(null).cancel();
        throw aborted;
      }

      StreamSubscription<List<int>>? subscription;
      late final StreamController<List<int>> response;
      Future<void> cancelResponse() {
        abort = null;
        return (subscription ??= incoming.listen(null)).cancel();
      }

      response = StreamController<List<int>>(
        onListen: () {
          if (response.isClosed) return;
          subscription = incoming.listen(
            response.add,
            onError: response.addError,
            onDone: () => unawaited(response.close()),
          );
        },
        onPause: () => subscription?.pause(),
        onResume: () => subscription?.resume(),
        onCancel: cancelResponse,
        sync: true,
      );
      abort = () {
        unawaited(cancelResponse());
        response.addError(aborted);
        unawaited(response.close());
      };

      final headers = <String, String>{};
      incoming.headers.forEach((name, values) {
        headers[name] = values.map((value) => value.trimRight()).join(',');
      });
      return http.StreamedResponse(
        response.stream.timeout(
          responseInactivity,
          onTimeout: (sink) {
            unawaited(cancelResponse());
            sink.addError(timedOut);
            sink.close();
          },
        ),
        incoming.statusCode,
        contentLength: incoming.contentLength < 0
            ? null
            : incoming.contentLength,
        request: request,
        headers: headers,
        isRedirect: incoming.isRedirect,
        persistentConnection: incoming.persistentConnection,
        reasonPhrase: incoming.reasonPhrase,
      );
    } catch (_) {
      abort = null;
      outgoing.abort();
      rethrow;
    }
  }

  @override
  void close() => _client.close(force: true);
}
