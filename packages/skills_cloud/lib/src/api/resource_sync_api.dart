part of 'cloud_api.dart';

enum ResourceSyncError {
  staleVersion,
  fileMissing,
  digestMismatch,
  fileTooLarge,
  quotaExceeded,
  storageLimitReached,
  cursorExpired,
  invalidRequest,
  signInRequired,
  rateLimited,
  unavailable,
}

sealed class ResourceSyncResult<T> {
  const ResourceSyncResult();
}

final class ResourceSyncSuccess<T> extends ResourceSyncResult<T> {
  const ResourceSyncSuccess(this.value);
  final T value;
}

final class ResourceSyncFailure<T> extends ResourceSyncResult<T> {
  const ResourceSyncFailure(this.code, {this.current, this.retryAfter});
  final ResourceSyncError code;
  final ResourceSyncRecord? current;
  final Duration? retryAfter;
}

typedef ResourceSyncPage = ({
  List<ResourceSyncRecord> changes,
  String nextCursor,
  bool more,
});

final class ResourceSyncRecord {
  ResourceSyncRecord({
    required this.id,
    required this.version,
    required this.updatedAt,
    this.kind,
    this.name,
    this.description,
    List<String> tags = const [],
    Map<String, Object?> value = const {},
  }) : tags = List.unmodifiable(tags),
       value = Map.unmodifiable(value);

  factory ResourceSyncRecord.fromJson(Object? raw) {
    final json = jsonObject(raw);
    final id = jsonString(json['resourceId']);
    final version = json['version'];
    final date = DateTime.tryParse(jsonString(json['updatedAt']));
    if (!_resourceId.hasMatch(id) ||
        version is! int ||
        version < 0 ||
        date == null) {
      throw const FormatException('resource_record');
    }
    if (json['deleted'] == true) {
      return ResourceSyncRecord(id: id, version: version, updatedAt: date);
    }
    final kind = jsonString(json['kind']);
    final name = jsonString(json['name']);
    final value = jsonObject(json['value']);
    final description = json['description'] as String?;
    final tags = jsonList(json['tags']).map(jsonString).toList();
    if (name.trim().isEmpty ||
        name.runes.length > 80 ||
        (description?.runes.length ?? 0) > 500 ||
        tags.length > 16 ||
        tags.any((tag) => tag.isEmpty || tag.runes.length > 32) ||
        tags.map((tag) => tag.toLowerCase()).toSet().length != tags.length) {
      throw const FormatException('resource_metadata');
    }
    switch (kind) {
      case 'text':
        if (utf8.encode(jsonString(value['text'])).length > 16 * 1024) {
          throw const FormatException('resource_text');
        }
      case 'color':
        final hex = jsonString(value['hex']);
        if (!RegExp(r'^#[a-fA-F0-9]{6}(?:[a-fA-F0-9]{2})?$').hasMatch(hex) ||
            (hex.length != 7 && hex.length != 9) ||
            (value['role'] != null && value['role'] is! String)) {
          throw const FormatException('resource_color');
        }
      case 'logo':
      case 'image':
      case 'document':
      case 'font':
        final sha = jsonString(value['sha256']);
        final size = value['size'];
        if (!_resourceSha.hasMatch(sha) ||
            size is! int ||
            size <= 0 ||
            size > ResourceSyncApi.maxFileBytes ||
            jsonString(value['contentType']).isEmpty ||
            jsonString(value['fileName']).isEmpty ||
            RegExp(r'[/\\\x00]').hasMatch(jsonString(value['fileName'])) ||
            const {'.', '..'}.contains(value['fileName'])) {
          throw const FormatException('resource_file');
        }
        if (kind == 'font') {
          jsonString(value['family']);
          jsonString(value['style']);
        }
      default:
        throw const FormatException('resource_kind');
    }
    return ResourceSyncRecord(
      id: id,
      version: version,
      updatedAt: date,
      kind: kind,
      name: name,
      description: description,
      tags: tags,
      value: value,
    );
  }

  final String id;
  final int version;
  final DateTime updatedAt;
  final String? kind;
  final String? name;
  final String? description;
  final List<String> tags;
  final Map<String, Object?> value;

  bool get deleted => kind == null;
  String? get sha256 => value['sha256'] as String?;

  bool sameContent(ResourceSyncRecord other) =>
      kind == other.kind &&
      name == other.name &&
      description == other.description &&
      tags.length == other.tags.length &&
      Iterable.generate(tags.length).every((i) => tags[i] == other.tags[i]) &&
      value.length == other.value.length &&
      value.entries.every(
        (entry) =>
            other.value.containsKey(entry.key) &&
            other.value[entry.key] == entry.value,
      );

  Map<String, Object?> input(int? expectedVersion) => {
    'expectedVersion': expectedVersion,
    'kind': kind,
    'name': name,
    'description': description,
    'tags': tags,
    'value': {
      for (final entry in value.entries)
        if (entry.value != null) entry.key: entry.value,
    },
  };
}

final _resourceId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
final _resourceSha = RegExp(r'^[a-f0-9]{64}$');

final class ResourceSyncApi {
  ResourceSyncApi(this._api);
  final CloudApi _api;
  final _inFlight = <Completer<void>>{};

  void cancelInFlight() {
    for (final abort in _inFlight) {
      if (!abort.isCompleted) abort.complete();
    }
  }

  static const maxFileBytes = 50 * 1024 * 1024;
  static const _timeout = Duration(seconds: 40);
  static const _root = '/v0/resources';

  Future<ResourceSyncResult<ResourceSyncPage>> changes(
    String? cursor, {
    int limit = 50,
  }) => _request(
    'GET',
    _root,
    query: {'cursor': ?cursor, 'limit': '$limit'},
    read: (response) async {
      final json = jsonObject(await CloudApi._readJsonBody(response));
      final next = jsonString(json['nextCursor']);
      if (next.isEmpty || next.length > 1024) {
        throw const FormatException('resource_cursor');
      }
      return (
        changes: jsonList(json['changes'])
            .map(ResourceSyncRecord.fromJson)
            .toList(),
        nextCursor: next,
        more: json['more'] as bool,
      );
    },
  );

  Future<ResourceSyncResult<ResourceSyncRecord>> put(
    ResourceSyncRecord record,
    int? expectedVersion,
  ) => _request(
    'PUT',
    '$_root/${_api._requestId(record.id)}',
    body: record.input(expectedVersion),
    read: (response) async {
      final current = ResourceSyncRecord.fromJson(
        await CloudApi._readJsonBody(response),
      );
      if (current.id != record.id || current.deleted) {
        throw const FormatException('resource_put');
      }
      return current;
    },
  );

  Future<ResourceSyncResult<void>> delete(String id, int expectedVersion) =>
      _request(
        'DELETE',
        '$_root/${_api._requestId(id)}',
        success: 204,
        query: {'expectedVersion': '$expectedVersion'},
        read: _empty,
      );

  Future<ResourceSyncResult<bool>> hasFile(String sha) => _request(
    'HEAD',
    _filePath(sha),
    missingIsFalse: true,
    read: (_) async => true,
  );

  Future<ResourceSyncResult<void>> uploadFile(
    String sha,
    File file,
    String type,
    int size,
  ) async {
    if (size <= 0 || size > maxFileBytes) {
      return const ResourceSyncFailure(ResourceSyncError.fileTooLarge);
    }
    return _request(
      'PUT',
      _filePath(sha),
      success: 201,
      transfer: true,
      file: file,
      size: size,
      contentType: type,
      read: _empty,
    );
  }

  Future<ResourceSyncResult<void>> downloadFile(
    String sha,
    File destination,
    int size,
  ) async {
    if (size <= 0 || size > maxFileBytes) {
      return const ResourceSyncFailure(ResourceSyncError.fileTooLarge);
    }
    var created = false;
    try {
      final result = await _request<void>(
        'GET',
        _filePath(sha),
        transfer: true,
        read: (response) async {
          if (response.contentLength != size) {
            throw const FormatException('resource_size');
          }
          await destination.create(exclusive: true);
          created = true;
          final file = await destination.open(mode: FileMode.writeOnly);
          try {
            var received = 0;
            final digest = await sha256
                .bind(
                  response.stream.asyncMap((bytes) async {
                    received += bytes.length;
                    if (received > size) {
                      throw const FormatException('resource_size');
                    }
                    await file.writeFrom(bytes);
                    return bytes;
                  }),
                )
                .single;
            if (received != size || digest.toString() != sha) {
              throw ResourceSyncError.digestMismatch;
            }
          } finally {
            await file.close();
          }
        },
      );
      if (result is ResourceSyncSuccess<void>) created = false;
      return result;
    } finally {
      if (created) await destination.delete();
    }
  }

  static Future<void> _empty(http.StreamedResponse response) =>
      response.stream.drain<void>();

  String _filePath(String sha) {
    if (!_resourceSha.hasMatch(sha)) {
      throw ArgumentError('Invalid resource digest');
    }
    return '$_root/files/$sha';
  }

  Future<ResourceSyncResult<T>> _request<T>(
    String method,
    String path, {
    int success = 200,
    Map<String, String>? query,
    Map<String, Object?>? body,
    File? file,
    int? size,
    String? contentType,
    bool missingIsFalse = false,
    bool transfer = false,
    required Future<T> Function(http.StreamedResponse) read,
  }) async {
    final abort = Completer<void>();
    _inFlight.add(abort);
    Timer? timer;
    void armTimeout() {
      if (abort.isCompleted) return;
      timer?.cancel();
      timer = Timer(_timeout, () {
        if (!abort.isCompleted) abort.complete();
      });
    }

    armTimeout();
    try {
      final session = await _api._session();
      if (abort.isCompleted) {
        return const ResourceSyncFailure(ResourceSyncError.unavailable);
      }
      if (session == null) {
        return const ResourceSyncFailure(ResourceSyncError.signInRequired);
      }
      final uri = _api.origin.resolve(path).replace(queryParameters: query);
      final request = file == null
          ? http.AbortableRequest(method, uri, abortTrigger: abort.future)
          : (_FileRequest(uri, file, abort.future, onProgress: armTimeout)
              ..contentLength = size);
      request.followRedirects = false;
      request.headers['authorization'] = 'Bearer ${session.token}';
      if (body != null) {
        (request as http.Request).body = jsonEncode(body);
        request.headers['content-type'] = 'application/json';
      }
      if (contentType != null) request.headers['content-type'] = contentType;
      final received = await Future.any([
        _api._client.send(request).then((response) async {
          if (abort.isCompleted) {
            await response.stream.listen((_) {}).cancel();
            throw ResourceSyncError.unavailable;
          }
          return response;
        }),
        abort.future.then<http.StreamedResponse>(
          (_) => throw ResourceSyncError.unavailable,
        ),
      ]);
      if (transfer) timer?.cancel();
      final response = transfer
          ? http.StreamedResponse(
              received.stream
                  .where((bytes) => bytes.isNotEmpty)
                  .timeout(_timeout),
              received.statusCode,
              headers: received.headers,
              contentLength: received.contentLength,
            )
          : received;
      final status = response.statusCode;
      if (status == success) return ResourceSyncSuccess(await read(response));
      if (missingIsFalse && status == 404) {
        await response.stream.listen((_) {}).cancel();
        return ResourceSyncSuccess(false as T);
      }
      if (status == 401) {
        await response.stream.listen((_) {}).cancel();
        await _api._forgetRejectedSession(request);
        return const ResourceSyncFailure(ResourceSyncError.signInRequired);
      }
      final retry = _retryAfter(response.headers['retry-after']);
      if (status == 429) {
        await response.stream.listen((_) {}).cancel();
        return ResourceSyncFailure(
          ResourceSyncError.rateLimited,
          retryAfter: retry,
        );
      }
      if (method == 'HEAD' || status < 400 || status >= 500) {
        await response.stream.listen((_) {}).cancel();
        return ResourceSyncFailure(
          ResourceSyncError.unavailable,
          retryAfter: retry,
        );
      }
      final error = jsonObject(await CloudApi._readJsonBody(response));
      final code =
          ResourceSyncError.values.asNameMap()[error['error']] ??
          ResourceSyncError.unavailable;
      return ResourceSyncFailure(
        code,
        retryAfter: retry,
        current:
            code == ResourceSyncError.staleVersion && error['current'] != null
            ? ResourceSyncRecord.fromJson(error['current'])
            : null,
      );
    } on ResourceSyncError catch (error) {
      return ResourceSyncFailure(error);
    } on Object {
      return const ResourceSyncFailure(ResourceSyncError.unavailable);
    } finally {
      _inFlight.remove(abort);
      timer?.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }
}
