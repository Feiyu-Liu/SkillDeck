part of 'cloud_api.dart';

/// Public Store requests share the Cloud API transport and error handling.
final class StoreApi {
  const StoreApi(this._api);

  final CloudApi _api;

  Future<CloudApiResult<({List<StoreChannel> channels, String? cursor})>>
  listChannels({String? cursor, int limit = 100, String? category}) =>
      _get('/v0/store/channels', (value) {
        final json = jsonObject(value);
        return (
          channels: List<StoreChannel>.unmodifiable(
            jsonList(json['channels']).map(StoreChannel.fromJson),
          ),
          cursor: nullableString(json['cursor']),
        );
      }, query: {'cursor': ?cursor, 'limit': '$limit', 'category': ?category});

  Future<CloudApiResult<StoreChannel>> readChannel(String channelId) =>
      _get(_channel(channelId), (value) {
        final channel = StoreChannel.fromJson(value);
        if (channel.channelId != channelId) {
          throw const FormatException('cloud_protocol');
        }
        return channel;
      });

  Future<CloudApiResult<StoreChannel>> readChannelBySlug(String slug) =>
      _get('/v0/store/skills/${storeSlug(slug)}', (value) {
        final channel = StoreChannel.fromJson(value);
        if (channel.slug != slug) throw const FormatException('cloud_protocol');
        return channel;
      });

  Future<CloudApiResult<({List<StoreReleaseSummary> releases, String? cursor})>>
  listReleases(String channelId, {String? cursor, int limit = 100}) =>
      _get('${_channel(channelId)}/releases', (value) {
        final json = jsonObject(value);
        return (
          releases: List<StoreReleaseSummary>.unmodifiable(
            jsonList(json['releases']).map(StoreReleaseSummary.fromJson),
          ),
          cursor: nullableString(json['cursor']),
        );
      }, query: {'cursor': ?cursor, 'limit': '$limit'});

  Future<CloudApiResult<StoreRelease>> readRelease(
    String channelId,
    String releaseId,
  ) => _get(_release(channelId, releaseId), (value) {
    final release = StoreRelease.fromJson(value);
    if (release.channelId != channelId ||
        release.summary.releaseId != releaseId) {
      throw const FormatException('cloud_protocol');
    }
    return release;
  });

  /// The Channel's current tier controls whether the caller can send a session.
  Future<CloudApiResult<String>> downloadReleasePack({
    required StoreChannel channel,
    required StoreRelease release,
    required String path,
    bool sendSession = false,
  }) async {
    if (channel.channelId != release.channelId) {
      throw ArgumentError('Release belongs to a different Channel');
    }
    if (release.pack.size > CloudApi.maxPackBytes) {
      return const ApiPackTooLarge(PackSizeLimit.packed);
    }
    return _api._downloadPack(
      '${_release(release.channelId, release.summary.releaseId)}/pack',
      digest: release.pack.sha256,
      path: path,
      authenticated: channel.tier == StoreTier.pro && sendSession,
      store: true,
    );
  }

  Future<CloudApiResult<({Uint8List bytes, String contentType})>> readMedia(
    PackDigest sha256,
  ) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      _api.origin.resolve('/v0/store/media/${sha256.value}'),
      abortTrigger: abort.future,
    )..followRedirects = false;
    try {
      final response = await _api._client.send(request);
      if (response.statusCode != 200) {
        return await _api._jsonResponse(
          response,
          (_) => throw const FormatException('cloud_protocol'),
          request,
        );
      }
      final type = response.headers['content-type'];
      final bound = switch (type) {
        'image/png' || 'image/jpeg' || 'image/webp' => 5000000,
        'video/mp4' => 50000000,
        _ => 0,
      };
      if (type == null || bound == 0 || (response.contentLength ?? 0) > bound) {
        return const ApiUnavailable(CloudFailureCode.protocol);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > bound) {
          return const ApiUnavailable(CloudFailureCode.protocol);
        }
        bytes.add(chunk);
      }
      return CloudApiSuccess((bytes: bytes.takeBytes(), contentType: type));
    } on FormatException {
      return const ApiUnavailable(CloudFailureCode.protocol);
    } on Exception {
      return const ApiUnavailable(CloudFailureCode.network);
    } finally {
      abort.complete();
    }
  }

  Future<CloudApiResult<StoreChangePage>> checkFeed({
    String? after,
    int limit = 1000,
  }) => _get(
    '/v0/store/changes',
    StoreChangePage.fromJson,
    query: {'after': ?after, 'limit': '$limit'},
  );

  Future<CloudApiResult<T>> _get<T>(
    String path,
    T Function(Object?) decode, {
    Map<String, String>? query,
  }) => _api._json('GET', path, decode, query: query, authenticated: false);

  String _channel(String id) => '/v0/store/channels/${storeId(id)}';
  String _release(String channelId, String releaseId) =>
      '${_channel(channelId)}/releases/${storeId(releaseId)}';
}
