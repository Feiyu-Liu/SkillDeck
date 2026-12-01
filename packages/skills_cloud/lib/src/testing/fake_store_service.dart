part of 'fake_cloud_service.dart';

extension _StoreRoute on FakeCloudService {
  http.Response _store(
    http.Request request,
    ({String account, String name})? session,
  ) {
    final uri = request.url;
    final parts = uri.pathSegments;
    final query = uri.queryParameters;
    final path = parts.skip(2).toList();
    final notFound = _json({'error': 'notFound'}, 404);
    if (request.method != 'GET') return notFound;

    switch (path) {
      case ['channels']:
        final listed = storeChannels.values.where((channel) {
          final listing = jsonObject(channel['listing']);
          return listing['listed'] == true &&
              (!query.containsKey('category') ||
                  jsonList(listing['categories']).contains(query['category']));
        });
        return _storePage('channels', listed, query);
      case ['skills', final slug]:
        final channel = storeChannels.values
            .where(
              (channel) =>
                  channel['slug'] == slug &&
                  jsonObject(channel['listing'])['listed'] == true,
            )
            .firstOrNull;
        return channel == null ? notFound : _json(channel);
      case ['channels', final id]:
        final channel = storeChannels[id];
        return channel == null ? notFound : _json(channel);
      case ['channels', final id, 'releases']:
        if (!storeChannels.containsKey(id)) return notFound;
        final releases = storeReleases.entries
            .toList()
            .reversed
            .where((entry) => entry.key.$1 == id)
            .map(
              (entry) => {
                for (final key in [
                  'releaseId',
                  'version',
                  'commit',
                  'manifest',
                  'state',
                  'publishedAt',
                ])
                  key: entry.value[key],
              },
            );
        return _storePage('releases', releases, query);
      case ['channels', final id, 'releases', final releaseId]:
        final release = storeReleases[(id, releaseId)];
        return release == null || !storeChannels.containsKey(id)
            ? notFound
            : _json(release);
      case ['channels', final id, 'releases', final releaseId, 'pack']:
        final channel = storeChannels[id];
        final release = storeReleases[(id, releaseId)];
        final bytes = storePacks[(id, releaseId)];
        if (channel == null || release == null || bytes == null) {
          return notFound;
        }
        if (channel['tier'] == 'pro') {
          if (session == null) return _json({'error': 'unauthorized'}, 401);
          if (!(_accounts[session.account]?.entitlements.contains('pro') ??
              false)) {
            return _json({
              'error': 'entitlementRequired',
              'entitlement': 'pro',
            }, 403);
          }
        }
        if (release['state'] == 'withdrawn') {
          return _json({'error': 'releaseWithdrawn'}, 410);
        }
        return http.Response.bytes(
          bytes,
          200,
          headers: {
            'content-length': '${bytes.length}',
            'content-type': 'application/x-git-packed-objects',
          },
        );
      case ['media', final digest]:
        final media = storeMedia[digest];
        return media == null
            ? notFound
            : http.Response.bytes(
                media.bytes,
                200,
                headers: {'content-type': media.contentType},
              );
      case ['changes']:
        final rawAfter = query['after'];
        final after = rawAfter == null ? 0 : int.parse(rawAfter);
        if (rawAfter != null &&
            (after < storeFeedFloor || after > storeChanges.length)) {
          return _json({'error': 'cursorExpired'}, 410);
        }
        final limit = _storeLimit(query, 1000);
        final entries = storeChanges
            .skip(after)
            .take(limit < storeFeedPageSize ? limit : storeFeedPageSize)
            .toList();
        final next = after + entries.length;
        return _json({
          'entries': entries,
          'cursor': '$next',
          'more': next < storeChanges.length,
        });
      default:
        return notFound;
    }
  }

  http.Response _storePage(
    String key,
    Iterable<Map<String, Object?>> entries,
    Map<String, String> query,
  ) {
    final offset = int.parse(query['cursor'] ?? '0');
    final limit = _storeLimit(query, 100);
    final page = entries.skip(offset).take(limit).toList();
    final next = offset + page.length;
    return _json({key: page, 'cursor': next < entries.length ? '$next' : null});
  }

  int _storeLimit(Map<String, String> query, int max) {
    final limit = int.parse(query['limit'] ?? '$max');
    if (limit < 1 || limit > max) throw const FormatException();
    return limit;
  }
}
