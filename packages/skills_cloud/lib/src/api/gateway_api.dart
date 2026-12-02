part of 'cloud_api.dart';

enum GatewayError {
  signInRequired,
  invalidInput,
  toolNotFound,
  insufficientCredits,
  spendingLimitReached,
  tooManyJobs,
  rateLimited,
  notAllowed,
  toolUnavailable,
  toolFailed,
  jobNotFound,
  unavailable,
}

sealed class GatewayResult<T> {
  const GatewayResult();
}

final class GatewaySuccess<T> extends GatewayResult<T> {
  const GatewaySuccess(this.value);
  final T value;
}

final class GatewayFailure<T> extends GatewayResult<T> {
  const GatewayFailure(this.code);
  final GatewayError code;
}

typedef GatewayTool = ({
  String name,
  String kind,
  String description,
  Map<String, Object?> inputSchema,
  Map<String, Object?> priceRule,
});

final class GatewayApi {
  GatewayApi(this._api);

  final CloudApi _api;
  static const _root = '/v0/gateway/tools';
  static final _name = RegExp(r'^[a-z0-9_]{1,64}$');

  Future<GatewayResult<List<GatewayTool>>> listTools() => _request(
    'GET',
    _root,
    (value) => [
      for (final item in jsonList(jsonObject(value)['tools']))
        _tool(jsonObject(item)),
    ],
  );

  Future<GatewayResult<int>> quote(String name, Object? input) =>
      _toolRequest(name, 'quote', input, (value) => positive(value['credits']));

  Future<GatewayResult<({Object? result, int credits})>> call(
    String name,
    Object? input,
  ) => _toolRequest(name, 'call', input, (value) {
    if (!value.containsKey('result')) throw const FormatException();
    return (result: value['result'], credits: positive(value['credits']));
  });

  Future<GatewayResult<T>> _toolRequest<T>(
    String name,
    String action,
    Object? input,
    T Function(Map<String, Object?>) decode,
  ) async {
    if (!_validName(name)) {
      return const GatewayFailure(GatewayError.toolNotFound);
    }
    if (input is! Map) {
      return const GatewayFailure(GatewayError.invalidInput);
    }
    final String body;
    try {
      body = jsonEncode(input);
    } on JsonUnsupportedObjectError {
      return const GatewayFailure(GatewayError.invalidInput);
    }
    if (utf8.encode(body).length > 64 * 1024) {
      return const GatewayFailure(GatewayError.invalidInput);
    }
    return _request(
      'POST',
      '$_root/$name/$action',
      (value) => decode(jsonObject(value)),
      body: body,
    );
  }

  Future<GatewayResult<T>> _request<T>(
    String method,
    String path,
    T Function(Object?) decode, {
    String? body,
  }) async {
    final abort = Completer<void>();
    try {
      final session = await _api._session();
      if (session == null) {
        return const GatewayFailure(GatewayError.signInRequired);
      }
      final request = http.AbortableRequest(
        method,
        _api.origin.resolve(path),
        abortTrigger: abort.future,
      )..followRedirects = false;
      request.headers['authorization'] = 'Bearer ${session.token}';
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = body;
      }
      return await _response(
        request,
        decode,
      ).timeout(const Duration(seconds: 40));
    } on Object {
      return const GatewayFailure(GatewayError.unavailable);
    } finally {
      abort.complete();
    }
  }

  Future<GatewayResult<T>> _response<T>(
    http.BaseRequest request,
    T Function(Object?) decode,
  ) async {
    final response = await _api._client.send(request);
    final status = response.statusCode;
    if (status == 401) {
      await response.stream.listen((_) {}).cancel();
      await _api._forgetRejectedSession(request);
      return const GatewayFailure(GatewayError.signInRequired);
    }
    if (status != 200 && status < 400) {
      await response.stream.listen((_) {}).cancel();
      return const GatewayFailure(GatewayError.unavailable);
    }
    final value = await CloudApi._readJsonBody(response);
    if (status == 200) return GatewaySuccess(decode(value));
    final code = jsonObject(value)['error'];
    if (status == 404 && code == 'notFound') {
      return const GatewayFailure(GatewayError.toolNotFound);
    }
    return GatewayFailure(
      GatewayError.values.asNameMap()[code] ?? GatewayError.unavailable,
    );
  }

  static bool _validName(String name) =>
      _name.firstMatch(name)?.end == name.length;

  static GatewayTool _tool(Map<String, Object?> value) {
    final name = jsonString(value['name']);
    if (!_validName(name)) throw const FormatException();
    return (
      name: name,
      kind: jsonString(value['kind']),
      description: jsonString(value['description']),
      inputSchema: jsonObject(value['inputSchema']),
      priceRule: jsonObject(value['priceRule']),
    );
  }
}
