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

sealed class GatewayCall {
  const GatewayCall();
}

final class GatewayInstant extends GatewayCall {
  const GatewayInstant(this.result, this.credits);

  final Object? result;
  final int credits;
}

final class GatewaySubmission extends GatewayCall {
  const GatewaySubmission(this.jobId, this.credits);

  final String jobId;
  final int credits;

  String get status => 'queued';
}

typedef GatewayOutput = ({Uri url, String contentType, int bytes});
typedef GatewayJob = ({
  String jobId,
  String tool,
  String status,
  int credits,
  String createdAt,
  String? finishedAt,
  List<GatewayOutput> files,
});

final class GatewayApi {
  GatewayApi(this._api);

  final CloudApi _api;
  static const _root = '/v0/gateway/tools';
  static const maxInputBytes = 16 * 1024;
  static const maxUploadBytes = 50000000;
  static const maxOutputBytes = 500000000;
  static final _jobId = RegExp(r'^job_[0-9a-f-]{36}$');
  static final _filePath = RegExp(
    r'^/v0/gateway/files/[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{43}$',
  );
  static const _jobStates = {'queued', 'running', 'succeeded', 'refunded'};
  static const _uploadTypes = {
    'image/png',
    'image/jpeg',
    'image/webp',
    'video/mp4',
  };
  static const _outputTypes = {
    ..._uploadTypes,
    'audio/mpeg',
    'audio/mp3',
    'audio/wav',
    'audio/x-wav',
  };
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

  Future<GatewayResult<GatewayCall>> call(String name, Object? input) =>
      _toolRequest(name, 'call', input, (value) {
        final credits = positive(value['credits']);
        if (value.containsKey('result')) {
          return GatewayInstant(value['result'], credits);
        }
        if (value['status'] != 'queued') throw const FormatException();
        return GatewaySubmission(_parseJobId(value['jobId']), credits);
      }, successStatuses: const {200, 202});

  Future<GatewayResult<GatewayJob>> readJob(String id) async {
    if (!_validJobId(id)) return const GatewayFailure(GatewayError.jobNotFound);
    return _request('GET', '/v0/gateway/jobs/$id', (raw) {
      final value = jsonObject(raw);
      final status = jsonString(value['status']);
      if (value['jobId'] != id || !_jobStates.contains(status)) {
        throw const FormatException();
      }
      final files = status == 'succeeded'
          ? [
              for (final raw in jsonList(value['files']))
                _output(jsonObject(raw)),
            ]
          : const <GatewayOutput>[];
      return (
        jobId: id,
        tool: jsonString(value['tool']),
        status: status,
        credits: positive(value['credits']),
        createdAt: jsonString(value['createdAt']),
        finishedAt: value['finishedAt'] as String?,
        files: List.unmodifiable(files),
      );
    });
  }

  Future<GatewayResult<String>> upload(
    File file,
    String contentType,
    int size,
  ) async {
    if (!_uploadTypes.contains(contentType) ||
        size <= 0 ||
        size > maxUploadBytes) {
      return const GatewayFailure(GatewayError.invalidInput);
    }
    return _request(
      'POST',
      '/v0/gateway/uploads',
      (raw) {
        final id = jsonString(jsonObject(raw)['uploadId']);
        if (id.length != 43 ||
            !RegExp(r'^upload_[0-9a-f-]{36}$').hasMatch(id)) {
          throw const FormatException();
        }
        return id;
      },
      file: file,
      contentType: contentType,
      size: size,
      successStatuses: const {201},
    );
  }

  /// Streams a signed output into the App's already reserved destination.
  Future<GatewayResult<void>> downloadOutput(
    GatewayOutput output,
    RandomAccessFile destination,
  ) async {
    if (!_validOutput(output)) {
      return const GatewayFailure(GatewayError.unavailable);
    }
    final abort = Completer<void>();
    Future<GatewayResult<void>> transfer() async {
      final request = http.AbortableRequest(
        'GET',
        output.url,
        abortTrigger: abort.future,
      )..followRedirects = false;
      final response = await _api._client
          .send(request)
          .timeout(const Duration(seconds: 40));
      if (response.statusCode != 200 ||
          response.headers['content-type'] != output.contentType ||
          response.contentLength != output.bytes) {
        await response.stream.listen((_) {}).cancel();
        return const GatewayFailure(GatewayError.unavailable);
      }
      var received = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 40),
      )) {
        received += chunk.length;
        if (received > output.bytes || abort.isCompleted) {
          return const GatewayFailure(GatewayError.unavailable);
        }
        await destination.writeFrom(chunk);
      }
      if (received != output.bytes) {
        return const GatewayFailure(GatewayError.unavailable);
      }
      return const GatewaySuccess(null);
    }

    try {
      // Signal abort before unwinding so the file is never used by a late chunk.
      final deadline = Timer(const Duration(minutes: 10), () {
        if (!abort.isCompleted) abort.complete();
      });
      try {
        return await transfer();
      } finally {
        deadline.cancel();
      }
    } on Object {
      return const GatewayFailure(GatewayError.unavailable);
    } finally {
      if (!abort.isCompleted) abort.complete();
    }
  }

  GatewayOutput _output(Map<String, Object?> value) {
    final bytes = value['bytes'];
    if (bytes is! int) throw const FormatException();
    final file = (
      url: Uri.parse(jsonString(value['url'])),
      contentType: jsonString(value['contentType']),
      bytes: bytes,
    );
    if (!_validOutput(file)) throw const FormatException();
    return file;
  }

  bool _validOutput(GatewayOutput output) {
    final uri = output.url;
    return _api.origin.owns(uri) &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.path.length <= 2066 &&
        _filePath.firstMatch(uri.path)?.end == uri.path.length &&
        _outputTypes.contains(output.contentType) &&
        output.bytes >= 0 &&
        output.bytes <= maxOutputBytes;
  }

  static bool _validJobId(String id) => id.length == 40 && _jobId.hasMatch(id);

  static String _parseJobId(Object? value) {
    final id = jsonString(value);
    if (!_validJobId(id)) throw const FormatException();
    return id;
  }

  Future<GatewayResult<T>> _toolRequest<T>(
    String name,
    String action,
    Object? input,
    T Function(Map<String, Object?>) decode, {
    Set<int> successStatuses = const {200},
  }) async {
    if (!isValidToolName(name)) {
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
    if (utf8.encode(body).length > maxInputBytes) {
      return const GatewayFailure(GatewayError.invalidInput);
    }
    return _request(
      'POST',
      '$_root/$name/$action',
      (value) => decode(jsonObject(value)),
      body: body,
      successStatuses: successStatuses,
    );
  }

  Future<GatewayResult<T>> _request<T>(
    String method,
    String path,
    T Function(Object?) decode, {
    String? body,
    File? file,
    String? contentType,
    int? size,
    Set<int> successStatuses = const {200},
  }) async {
    final abort = Completer<void>();
    try {
      final session = await _api._session();
      if (session == null) {
        return const GatewayFailure(GatewayError.signInRequired);
      }
      final uri = _api.origin.resolve(path);
      final http.BaseRequest request;
      if (file == null) {
        request = http.AbortableRequest(
          method,
          uri,
          abortTrigger: abort.future,
        );
        if (body != null) {
          request.headers['content-type'] = 'application/json';
          (request as http.Request).body = body;
        }
      } else {
        request = _FileRequest(uri, file, abort.future, method: method)
          ..contentLength = size!
          ..headers['content-type'] = contentType!;
      }
      request.followRedirects = false;
      request.headers['authorization'] = 'Bearer ${session.token}';
      return await _response(request, decode, successStatuses).timeout(
        file == null ? const Duration(seconds: 40) : const Duration(minutes: 5),
      );
    } on Object {
      return const GatewayFailure(GatewayError.unavailable);
    } finally {
      abort.complete();
    }
  }

  Future<GatewayResult<T>> _response<T>(
    http.BaseRequest request,
    T Function(Object?) decode,
    Set<int> successStatuses,
  ) async {
    final response = await _api._client.send(request);
    final status = response.statusCode;
    if (status == 401) {
      await response.stream.listen((_) {}).cancel();
      await _api._forgetRejectedSession(request);
      return const GatewayFailure(GatewayError.signInRequired);
    }
    if (!successStatuses.contains(status) && status < 400) {
      await response.stream.listen((_) {}).cancel();
      return const GatewayFailure(GatewayError.unavailable);
    }
    final value = await CloudApi._readJsonBody(response);
    if (successStatuses.contains(status)) return GatewaySuccess(decode(value));
    final code = jsonObject(value)['error'];
    if (status == 404 && code == 'notFound') {
      return const GatewayFailure(GatewayError.toolNotFound);
    }
    return GatewayFailure(
      GatewayError.values.asNameMap()[code] ?? GatewayError.unavailable,
    );
  }

  static bool isValidToolName(String name) =>
      _name.firstMatch(name)?.end == name.length;

  static GatewayTool _tool(Map<String, Object?> value) {
    final name = jsonString(value['name']);
    if (!isValidToolName(name)) throw const FormatException();
    return (
      name: name,
      kind: jsonString(value['kind']),
      description: jsonString(value['description']),
      inputSchema: jsonObject(value['inputSchema']),
      priceRule: jsonObject(value['priceRule']),
    );
  }
}
