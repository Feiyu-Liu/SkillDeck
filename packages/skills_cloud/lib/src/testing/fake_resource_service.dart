part of 'fake_cloud_service.dart';

final class _FakeResources {
  int sequence = 0;
  int floor = 0;
  final rows = <String, ({int sequence, Map<String, Object?> body})>{};
  final files = <String, ({List<int> bytes, String type})>{};
}

extension on FakeCloudService {
  http.Response _resourceRoute(http.Request request, String account) {
    final state = _resources.putIfAbsent(account, _FakeResources.new);
    final segments = request.url.pathSegments;
    final query = request.url.queryParameters;
    http.Response error(int status, String code) =>
        _json({'error': code}, status);
    if (segments.length == 2 && request.method == 'GET') {
      final cursor = query['cursor'];
      var ceiling = state.sequence;
      var offset = 0;
      var snapshot = cursor == null;
      if (cursor != null) {
        final parts = cursor.split(':');
        if (parts.first != account ||
            (parts.length != 2 && parts.length != 3)) {
          return error(410, 'cursorExpired');
        }
        final position = int.parse(parts[1]);
        if (position < state.floor || position > state.sequence) {
          return error(410, 'cursorExpired');
        }
        snapshot = parts.length == 3;
        if (snapshot) {
          ceiling = position;
          offset = int.parse(parts[2]);
        } else {
          offset = position;
        }
      }
      final count = int.parse(query['limit'] ?? '500')
          .clamp(1, resourcePageSize);
      final records =
          state.rows.values
              .where(
                (row) =>
                    row.sequence > offset &&
                    (!snapshot || row.sequence <= ceiling),
              )
              .toList()
            ..sort((a, b) => a.sequence.compareTo(b.sequence));
      final page = records.take(count).toList();
      final more = records.length > count;
      return _json({
        'changes': page.map((row) => row.body).toList(),
        'nextCursor': snapshot && more
            ? '$account:$ceiling:${page.last.sequence}'
            : '$account:${more ? page.last.sequence : ceiling}',
        'more': more,
      });
    }
    if (segments.length == 4 && segments[2] == 'files') {
      final sha = segments.last;
      final file = state.files[sha];
      if (request.method == 'PUT') {
        final bytes = request.bodyBytes;
        if (bytes.isEmpty || bytes.length > ResourceSyncApi.maxFileBytes) {
          return error(413, 'fileTooLarge');
        }
        if (sha256.convert(bytes).toString() != sha) {
          return error(400, 'digestMismatch');
        }
        if (file == null &&
            state.files.values.fold<int>(
                  bytes.length,
                  (size, file) => size + file.bytes.length,
                ) >
                resourceBytesLimit) {
          return error(403, 'quotaExceeded');
        }
        resourceUploads++;
        state.files[sha] = (
          bytes: bytes,
          type: request.headers['content-type']!,
        );
        return http.Response('', 201);
      }
      if (file == null) return error(404, 'notFound');
      return http.Response.bytes(
        request.method == 'HEAD' ? [] : file.bytes,
        200,
        headers: {
          'content-length': '${file.bytes.length}',
          'content-type': file.type,
        },
      );
    }
    if (segments.length != 3) return error(400, 'invalidRequest');
    final id = segments.last;
    final current = state.rows[id]?.body;
    http.Response stale() =>
        _json({'error': 'staleVersion', 'current': current}, 409);
    final timestamp = _now().toUtc().toIso8601String();
    if (request.method == 'DELETE') {
      if (current?['deleted'] == true) return http.Response('', 204);
      if (current == null ||
          int.parse(query['expectedVersion']!) != current['version']) {
        return stale();
      }
      state.rows[id] = (
        sequence: ++state.sequence,
        body: {
          'resourceId': id,
          'version': (current['version'] as int) + 1,
          'updatedAt': timestamp,
          'deleted': true,
        },
      );
      return http.Response('', 204);
    }
    if (request.method != 'PUT') return error(400, 'invalidRequest');
    final input = jsonObject(jsonDecode(request.body));
    final expected = input.remove('expectedVersion');
    final value = jsonObject(input['value']);
    if (current != null &&
        current['kind'] != null &&
        current['kind'] != input['kind']) {
      return error(400, 'invalidRequest');
    }
    if (expected != current?['version'] || current?['deleted'] == true) {
      return stale();
    }
    if (current == null &&
        state.rows.values.where((row) => row.body['deleted'] != true).length >=
            resourceCountLimit) {
      return error(403, 'storageLimitReached');
    }
    if (value['sha256'] case final String sha) {
      if (loseResourceFileOnPut) {
        loseResourceFileOnPut = false;
        state.files.remove(sha);
      }
      if (!state.files.containsKey(sha)) return error(409, 'fileMissing');
    }
    if (current != null &&
        input.entries.every(
          (entry) => jsonEncode(entry.value) == jsonEncode(current[entry.key]),
        )) {
      return _json(current);
    }
    final record = {
      'resourceId': id,
      'version': ((current?['version'] as int?) ?? 0) + 1,
      'updatedAt': timestamp,
      'deleted': false,
      ...input,
    };
    state.rows[id] = (sequence: ++state.sequence, body: record);
    return _json(record);
  }
}
