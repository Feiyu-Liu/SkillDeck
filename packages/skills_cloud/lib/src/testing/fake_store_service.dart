part of 'fake_cloud_service.dart';

extension _StoreRoute on FakeCloudService {
  http.Response _store(
    http.Request request,
    ({String account, CloudDevice device})? session,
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
                  listing['category'] == query['category']);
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
                  'license',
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

extension FakeStoreFixtures on FakeCloudService {
  /// Seeds a task Channel and a templates Channel for Store integration tests.
  void seedStoreListings({bool htmlMedia = false}) {
    const bytes = [1, 2, 3];
    final digest = sha256.convert(bytes).toString();
    final image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aV2sAAAAASUVORK5CYII=',
    );
    final imageDigest = sha256.convert(image).toString();
    storeMedia[imageDigest] = (bytes: image, contentType: 'image/png');
    final html = utf8.encode(
      '<svg viewBox="0 0 1 1"><rect width="1" height="1" /></svg>',
    );
    final htmlDigest = sha256.convert(html).toString();
    if (htmlMedia) {
      storeMedia[htmlDigest] = (
        bytes: html,
        contentType: 'text/html; charset=utf-8',
      );
    }
    final blob = {'sha256': digest, 'size': bytes.length};
    final publishedAt = _now().toUtc().toIso8601String();

    for (final isTask in [true, false]) {
      final id = isTask ? 'expenses' : 'pitch-decks';
      final title = isTask
          ? 'Expense Sheet from Receipts'
          : 'Investor Pitch Decks';
      final release = <String, Object?>{
        'channelId': id,
        'releaseId': 'first',
        'version': '1.0.0',
        'commit': 'a' * 40,
        'license': 'MIT',
        'state': 'available',
        'publishedAt': publishedAt,
        'withdrawnAt': null,
        'manifest': {
          'schema': 1,
          'name': id,
          'tree': 'b' * 40,
          'entitlement': null,
          'minAppVersion': null,
        },
        'pack': blob,
        'archive': blob,
        'files': [
          {'path': 'SKILL.md', 'size': bytes.length},
        ],
        'notes': {'en': 'First release'},
      };
      storeReleases[(id, 'first')] = release;
      storePacks[(id, 'first')] = bytes;
      storeChannels[id] = {
        'channelId': id,
        'slug': id,
        'version': 1,
        'tier': 'free',
        'updatedAt': publishedAt,
        'latest': release,
        'listing': {
          'listed': true,
          'rank': 10,
          'category': isTask ? 'work' : 'design-media',
          'subcategory': isTask ? 'spreadsheets-data' : 'decks',
          'browseAs': isTask ? 'task' : 'templates',
          'agents': ['claude-code', 'codex'],
          'connectors': [
            {'id': 'google-drive', 'optional': true},
            {'id': 'google-sheets', 'optional': true},
          ],
          'usesCredits': false,
          'locales': {
            'en': {
              'title': title,
              'summary': isTask
                  ? 'Turn receipt photos into an expense sheet.'
                  : 'Start a pitch deck with a prepared outline.',
              'body': isTask
                  ? 'Review your receipts.'
                  : 'Choose a deck template.',
              'tags': isTask ? ['Receipts', 'Expenses'] : ['Pitch decks'],
              'sampleRun': isTask
                  ? {
                      'caption': '40 receipt photos',
                      'give': ['40 photos of receipts.'],
                      'steps': ['Reads every receipt.'],
                      'get': ['An expense sheet.'],
                    }
                  : null,
              'examplePrompts': [
                isTask ? 'Summarize my receipts.' : 'Outline my pitch.',
              ],
              'uses': [isTask ? 'Receipt photos or PDFs.' : 'Company notes.'],
              'access': ['Reads only the files you give it.'],
              'limitations': [
                isTask
                    ? 'Does not convert currencies.'
                    : 'Does not send your deck.',
              ],
            },
          },
          'templates': [
            if (!isTask)
              {
                'id': 'investor-pitch',
                'media': imageDigest,
                'locales': {
                  'en': {'title': 'Investor Pitch'},
                  'zh': {'title': '投资人路演'},
                },
              },
          ],
          'media': [
            if (htmlMedia)
              {
                'kind': 'html',
                'role': 'hero',
                'sha256': htmlDigest,
                'poster': imageDigest,
                'alt': {'en': 'HTML preview'},
              },
            {
              'sha256': imageDigest,
              'kind': 'image',
              'role': 'card',
              'locale': 'zh',
              'label': {'en': 'Example', 'zh': '示例'},
              'alt': {'en': 'Preview'},
            },
          ],
        },
      };
    }
  }
}
