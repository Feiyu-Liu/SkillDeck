import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:test/test.dart';

const packBytes = [1, 2, 3];
final digest = PackDigest(sha256.convert(packBytes).toString());
final origin = CloudServiceOrigin.parse('https://store.example.invalid');

Map<String, Object?> release(
  String channelId,
  String releaseId,
  int day, {
  bool withdrawn = false,
  int schema = 1,
  String? minAppVersion,
  int size = 3,
}) {
  final date = DateTime.utc(2026, 12, day).toIso8601String();
  return {
    'channelId': channelId,
    'releaseId': releaseId,
    'version': '1.0.$day',
    'commit': 'a' * 40,
    'state': withdrawn ? 'withdrawn' : 'available',
    'publishedAt': date,
    'withdrawnAt': withdrawn ? date : null,
    'manifest': {
      'schema': schema,
      'name': 'skill',
      'tree': 'b' * 40,
      'entitlement': null,
      'minAppVersion': minAppVersion,
      'unknown': {'any': true},
    },
    'pack': {'sha256': digest.value, 'size': size},
    'archive': {'sha256': digest.value, 'size': size},
    'files': [
      {'path': 'SKILL.md', 'size': 42},
    ],
    'notes': {'en': 'Release notes'},
  };
}

Map<String, Object?> channel(
  String id,
  Map<String, Object?>? latest, {
  int version = 1,
  bool pro = false,
  bool listed = true,
}) => {
  'channelId': id,
  'slug': 'skill-$id',
  'version': version,
  'tier': pro ? 'pro' : 'free',
  'latest': latest,
  'updatedAt': '2026-12-02T00:00:00.000Z',
  'listing': {
    'listed': listed,
    'rank': 10,
    'category': 'design-media',
    'subcategory': 'video',
    'locales': {
      'en': {'title': 'Launch video', 'summary': 'Summary', 'body': 'Body'},
      'zh': {'title': '视频', 'summary': '简介', 'body': '正文'},
    },
    'media': [
      {
        'kind': 'image',
        'role': 'card',
        'sha256': digest.value,
        'alt': {'en': 'Preview'},
      },
    ],
  },
  'ignored': 'future field',
};

void main() {
  late FakeCloudService service;
  late InMemoryCloudSessionStore sessions;
  late CloudApi cloud;
  late StoreApi api;
  late List<http.Request> requests;

  setUp(() {
    service = FakeCloudService();
    addTearDown(service.client.close);
    sessions = InMemoryCloudSessionStore();
    cloud = CloudApi(
      client: service.client,
      origin: origin,
      sessions: sessions,
    );
    api = StoreApi(cloud);
    requests = [];
    service.beforeRequest = (request) async => requests.add(request);
  });

  Future<String> signIn() async {
    final token = service.session('owner');
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    return token;
  }

  void addChannel(String id, {bool pro = false, bool listed = true}) {
    final value = release(id, 'old', 1);
    service.storeChannels[id] = channel(id, value, pro: pro, listed: listed);
    service.storeReleases[(id, 'old')] = value;
    service.storePacks[(id, 'old')] = packBytes;
  }

  void changed(String id, int version) => service.storeChanges.add({
    'kind': 'channel',
    'id': id,
    'version': version,
  });

  test(
    'public Store reads decode contract values and omit Authorization',
    () async {
      await signIn();
      addChannel('free');
      addChannel('pro', pro: true);
      addChannel('hidden', listed: false);
      final preview = (bytes: <int>[4, 5], contentType: 'image/png');
      service.storeMedia[digest.value] = preview;
      changed('free', 1);
      service.storeChanges.add({'kind': 'future', 'payload': {}});
      final list = _ok(
        await api.listChannels(limit: 1, category: 'design-media'),
      );
      expect(list.channels.map((channel) => channel.channelId), ['free']);
      expect(list.cursor, '1');
      final next = _ok(await api.listChannels(cursor: list.cursor));
      expect(next.channels.single.tier, StoreTier.pro);
      expect(next.cursor, isNull);
      final read = _ok(await api.readChannel('hidden'));
      expect(read.listing.listed, isFalse);
      final bySlug = _ok(await api.readChannelBySlug('skill-pro'));
      expect(bySlug.channelId, 'pro');
      expect(bySlug.listing.locales['zh']?.title, '视频');
      expect(bySlug.listing.media.single.alt, {'en': 'Preview'});

      final future = release('pro', 'new', 2, schema: 2, withdrawn: true);
      service.storeReleases[('pro', 'new')] = future;
      final releases = _ok(await api.listReleases('pro', limit: 1));
      expect(releases.releases.single.version, '1.0.2');
      expect(releases.releases.single.state, StoreReleaseState.withdrawn);
      expect(releases.releases.single.manifest.needsNewerSchema, isTrue);
      expect(
        _ok(await api.listReleases('pro', cursor: releases.cursor))
            .releases
            .single
            .releaseId,
        'old',
      );
      final full = _ok(await api.readRelease('pro', 'new'));
      expect(full.summary.manifest.schema, 2);
      expect(full.pack.sha256, digest);
      expect(full.archive.size, 3);
      expect(full.files.single, (path: 'SKILL.md', size: 42));
      expect(full.notes, {'en': 'Release notes'});
      expect(full.withdrawnAt, DateTime.utc(2026, 12, 2));

      final media = _ok(await api.readMedia(digest));
      expect(media.bytes, preview.bytes);
      expect(media.contentType, preview.contentType);
      final page = _ok(await api.checkFeed());
      expect(page.entries.single.id, 'free');
      expect(page.cursor, '2');
      expect(page.more, isFalse);
      expect(
        requests.every(
          (request) => !request.headers.containsKey('authorization'),
        ),
        isTrue,
      );
    },
  );

  test(
    'v0.3.1 fixture Listings and Releases decode through StoreApi',
    () async {
      service.seedStoreListings();
      final all = _ok(await api.listChannels());
      expect(all.channels.map((channel) => channel.slug), [
        'expenses',
        'pitch-decks',
      ]);
      final work = _ok(await api.listChannels(category: 'work'))
          .channels
          .single;
      expect(work.slug, 'expenses');
      expect(work.listing.category, 'work');
      expect(work.listing.subcategory, 'spreadsheets-data');
      expect(work.listing.browseAs, 'task');
      expect(work.listing.agents, ['claude-code', 'codex']);
      expect(
        work.listing.connectors.map(
          (connector) => (connector.id, connector.optional),
        ),
        [('google-drive', true), ('google-sheets', true)],
      );
      expect(work.listing.usesCredits, isFalse);
      final en = work.listing.locales['en']!;
      expect(en.title, 'Expense Sheet from Receipts');
      expect(en.tags, ['Receipts', 'Expenses']);
      expect(en.sampleRun?.caption, '40 receipt photos');
      expect(en.sampleRun?.give, ['40 photos of receipts.']);
      expect(en.sampleRun?.steps, ['Reads every receipt.']);
      expect(en.sampleRun?.get, ['An expense sheet.']);
      expect(en.examplePrompts, ['Summarize my receipts.']);
      expect(en.uses, ['Receipt photos or PDFs.']);
      expect(en.access, ['Reads only the files you give it.']);
      expect(en.limitations, ['Does not convert currencies.']);
      final media = work.listing.media.single;
      expect(media.role, 'card');
      expect(media.locale, 'zh');
      expect(media.label, {'en': 'Example', 'zh': '示例'});

      final deck = _ok(await api.listChannels(category: 'design-media'))
          .channels
          .single;
      expect(deck.listing.browseAs, 'templates');
      final template = deck.listing.templates.single;
      expect(template.id, 'investor-pitch');
      expect(template.media, deck.listing.media.single.sha256);
      expect(template.locales, {'en': 'Investor Pitch', 'zh': '投资人路演'});
      expect(deck.latest?.license, 'MIT');
      expect(
        _ok(await api.listReleases(deck.channelId)).releases.single.license,
        'MIT',
      );
      final release = _ok(await api.readRelease(deck.channelId, 'first'));
      expect(release.license, 'MIT');
      expect(release.summary.license, 'MIT');
    },
  );

  test(
    'minimal unlisted Listing gives defaults for missing optional fields',
    () async {
      service.storeChannels['draft'] = {
        ...channel('draft', null, listed: false),
        'listing': {
          'listed': false,
          'rank': 0,
          'locales': {
            'en': {'title': '', 'summary': '', 'body': ''},
          },
          'media': <Object?>[],
        },
      };
      final listing = _ok(await api.readChannel('draft')).listing;
      expect(listing.listed, isFalse);
      expect(listing.category, isNull);
      expect(listing.subcategory, isNull);
      expect(listing.browseAs, isNull);
      expect(listing.agents, isEmpty);
      expect(listing.connectors, isEmpty);
      expect(listing.usesCredits, isFalse);
      expect(listing.templates, isEmpty);
      final text = listing.locales['en']!;
      expect(text.tags, isEmpty);
      expect(text.sampleRun, isNull);
      expect(text.examplePrompts, isEmpty);
      expect(text.uses, isEmpty);
      expect(text.access, isEmpty);
      expect(text.limitations, isEmpty);
      expect(StoreRelease.fromJson(release('draft', 'old', 1)).license, isNull);
    },
  );

  test('unknown Store IDs and extra fields remain readable', () async {
    addChannel('future');
    final base = service.storeChannels['future']!;
    final listing = base['listing']! as Map<String, Object?>;
    service.storeChannels['future'] = {
      ...base,
      'listing': {
        ...listing,
        'category': 'future-category',
        'subcategory': 'future-subcategory',
        'browseAs': 'future-presentation',
        'agents': ['future-agent'],
        'connectors': [
          {'id': 'future-connector', 'optional': true},
        ],
        'usesCredits': true,
        'newField': {'kind': 'future'},
        'media': [
          {
            'kind': 'image',
            'role': 'future-role',
            'sha256': digest.value,
            'alt': {'en': 'Preview'},
          },
        ],
      },
    };
    final result = _ok(await api.readChannel('future')).listing;
    expect(result.category, 'future-category');
    expect(result.subcategory, 'future-subcategory');
    expect(result.browseAs, 'future-presentation');
    expect(result.agents, ['future-agent']);
    expect(result.connectors.single.id, 'future-connector');
    expect(result.usesCredits, isTrue);
    expect(result.media.single.role, 'future-role');
  });

  test(
    'HTML media and its poster are readable through the fake Store',
    () async {
      service.seedStoreListings(htmlMedia: true);
      final listing = _ok(await api.readChannel('expenses')).listing;
      final html = listing.media.singleWhere(
        (item) => item.kind == StoreMediaKind.html,
      );
      expect(html.poster, isNotNull);
      expect(
        service.storeMedia[html.sha256.value]?.contentType,
        startsWith('text/html'),
      );
      expect(service.storeMedia[html.poster!.value]?.contentType, 'image/png');
    },
  );

  test(
    'unknown media and unreadable template covers do not invalidate a listing',
    () {
      final json = channel('future', null)['listing']! as Map<String, Object?>;
      final future = 'f' * 64;
      Map<String, Object?> template(String id, String cover) => {
        'id': id,
        'media': cover,
        'locales': {
          'en': {'title': id},
        },
      };
      final listing = StoreListing.fromJson({
        ...json,
        'media': [
          {'kind': 'unknown', 'sha256': future},
          {
            'kind': 'image',
            'role': 'hero',
            'sha256': digest.value,
            'alt': {'en': 'Cover'},
          },
        ],
        'templates': [
          template('unknown-kind', future),
          template('bad-cover', 'bad'),
          template('usable', digest.value),
        ],
      });
      expect(listing.media.single.kind, StoreMediaKind.image);
      expect(listing.media.single.poster, isNull);
      expect(listing.templates.single.id, 'usable');
    },
  );

  test('wrong JSON types in Store fields return protocol errors', () async {
    addChannel('wrong');
    final base = service.storeChannels['wrong']!;
    final listing = base['listing']! as Map<String, Object?>;
    for (final entry in <String, Object?>{
      'category': 1,
      'agents': 'codex',
      'usesCredits': 'true',
      'templates': null,
    }.entries) {
      service.storeChannels['wrong'] = {
        ...base,
        'listing': {...listing, entry.key: entry.value},
      };
      expect(
        await api.readChannel('wrong'),
        isA<ApiUnavailable>().having(
          (error) => error.code,
          'code',
          CloudFailureCode.protocol,
        ),
        reason: entry.key,
      );
    }
  });

  test(
    'media selection falls back from requested locale to neutral to English',
    () {
      final json = channel('media', null)['listing']! as Map<String, Object?>;
      Map<String, Object?> item(
        String role,
        String caption, [
        String? locale,
      ]) => {
        'kind': 'image',
        'sha256': digest.value,
        'role': role,
        'locale': ?locale,
        'alt': {'en': caption},
      };
      final listing = StoreListing.fromJson({
        ...json,
        'media': [
          item('card', 'English', 'en'),
          item('card', 'Neutral'),
          item('card', 'Chinese', 'zh'),
          item('hero', 'English hero', 'en'),
          item('gallery', 'Chinese gallery', 'zh'),
        ],
      });
      expect(listing.mediaForRole('card', 'zh')?.alt['en'], 'Chinese');
      expect(listing.mediaForRole('card', 'en')?.alt['en'], 'English');
      expect(listing.mediaForRole('card', 'ja')?.alt['en'], 'Neutral');
      expect(listing.mediaForRole('hero', 'zh')?.alt['en'], 'English hero');
      expect(listing.mediaForRole('gallery', 'en'), isNull);
    },
  );

  test('minimum App versions respect numeric and prerelease ordering', () {
    final stable = StoreRelease.fromJson(
      release('free', 'old', 1, minAppVersion: '1.9.0'),
    );
    expect(stable.summary.manifest.needsNewerApp('1.9.0-beta.10'), isTrue);
    expect(stable.summary.manifest.needsNewerApp('1.9.0+42'), isFalse);
    final preview = StoreRelease.fromJson(
      release('free', 'old', 1, minAppVersion: '1.9.0-rc.10'),
    );
    expect(preview.summary.manifest.needsNewerApp('1.9.0-rc.2'), isTrue);
    expect(preview.summary.manifest.needsNewerApp('1.9.0-rc.11'), isFalse);
    expect(preview.summary.manifest.needsNewerApp('1.9.0'), isFalse);
  });

  test(
    'public Store reads return typed errors without clearing a session',
    () async {
      final token = await signIn();
      for (final result in [
        await api.readChannel('missing'),
        await api.readChannelBySlug('skill-missing'),
        await api.listReleases('missing'),
        await api.readRelease('missing', 'old'),
        await api.readMedia(digest),
      ]) {
        expect(result, isA<ApiNotFound>());
      }
      addChannel('free');
      for (final result in [
        await api.listChannels(limit: 0),
        await api.listReleases('free', limit: 0),
        await api.checkFeed(limit: 0),
        await api.checkFeed(after: 'invalid'),
      ]) {
        expect(result, isA<ApiInvalidRequest>());
      }
      expect(await api.checkFeed(after: '1'), isA<ApiCursorExpired>());
      const wait = Duration(seconds: 43);
      service.failNext(path: '/v0/store/channels', retryAfter: wait);
      final unavailable = await api.listChannels() as ApiUnavailable;
      expect(unavailable.code, CloudFailureCode.server);
      expect(unavailable.retryAfter, wait);
      service.failNext(
        path: '/v0/store/media/${digest.value}',
        afterCommit: true,
      );
      expect(
        await api.readMedia(digest),
        isA<ApiUnavailable>().having(
          (failure) => failure.code,
          'code',
          CloudFailureCode.network,
        ),
      );
      service.failNext(path: '/v0/store/channels', status: 401);
      expect(await api.listChannels(), isA<ApiSignInRequired>());
      expect((await sessions.read(origin))?.token, token);
      service.storeChannels['free']!['slug'] = 'different';
      expect(
        await api.readChannel('free'),
        isA<CloudApiSuccess<StoreChannel>>(),
      );
      service.storeChannels['free']!['channelId'] = 'other';
      expect(
        await api.readChannel('free'),
        isA<ApiUnavailable>().having(
          (failure) => failure.code,
          'code',
          CloudFailureCode.protocol,
        ),
      );
    },
  );

  test('packs send a session only for an opted-in Pro Channel', () async {
    final token = await signIn();
    addChannel('free');
    addChannel('pro', pro: true);
    final dir = await Directory.systemTemp.createTemp('store-pack-');
    addTearDown(() => dir.delete(recursive: true));

    Future<CloudApiResult<String>> download(
      String id,
      String name, {
      bool optIn = false,
    }) async {
      final selected = _ok(await api.readChannel(id));
      final selectedRelease = _ok(await api.readRelease(id, 'old'));
      return api.downloadReleasePack(
        channel: selected,
        release: selectedRelease,
        path: '${dir.path}/$name',
        sendSession: optIn,
      );
    }

    expect(await download('free', 'free'), isA<CloudApiSuccess<String>>());
    expect(await File('${dir.path}/free').readAsBytes(), packBytes);
    expect(
      await download('free', 'existing', optIn: true),
      isA<CloudApiSuccess<String>>(),
    );
    expect(await download('free', 'existing'), isA<ApiUnavailable>());
    expect(await File('${dir.path}/existing').readAsBytes(), packBytes);
    expect(await download('pro', 'anonymous'), isA<ApiSignInRequired>());
    expect((await sessions.read(origin))?.token, token);
    expect(
      await download('pro', 'ineligible', optIn: true),
      isA<ApiEntitlementRequired>(),
    );
    service.setBilling(
      'owner',
      status: 'active',
      plan: 'monthly',
      entitlements: ['pro'],
    );
    expect(
      await download('pro', 'eligible', optIn: true),
      isA<CloudApiSuccess<String>>(),
    );
    expect(await File('${dir.path}/eligible').readAsBytes(), packBytes);
    expect(await File('${dir.path}/anonymous').exists(), isFalse);
    expect(await File('${dir.path}/ineligible').exists(), isFalse);
    expect(
      requests
          .where((r) => r.url.path.endsWith('/pack'))
          .map((r) => r.headers['authorization']),
      [null, null, null, 'Bearer $token', 'Bearer $token'],
    );

    service.storeReleases[('free', 'old')]!['state'] = 'withdrawn';
    expect(await download('free', 'withdrawn'), isA<ApiReleaseWithdrawn>());
    service.storeReleases[('free', 'old')]!['state'] = 'available';
    service.storePacks.remove(('free', 'old'));
    expect(await download('free', 'missing'), isA<ApiNotFound>());
    expect(await File('${dir.path}/withdrawn').exists(), isFalse);
    expect(await File('${dir.path}/missing').exists(), isFalse);
    await sessions.delete(origin);
    service.storePacks[('free', 'old')] = packBytes;
    expect(
      await download('free', 'signed-out'),
      isA<CloudApiSuccess<String>>(),
    );
  });

  test(
    'pack rejects oversized responses before reading and deletes failed output',
    () async {
      final dir = await Directory.systemTemp.createTemp('store-pack-');
      addTearDown(() => dir.delete(recursive: true));
      final source = release('free', 'old', 1);
      final selected = StoreChannel.fromJson(channel('free', source));
      final path = '${dir.path}/pack';
      var read = 0, declared = CloudApi.maxPackBytes + 1;
      Stream<List<int>> body() async* {
        read++;
        yield [4, 5, 6];
      }

      final client = MockClient.streaming((request, _) async {
        expect(request.followRedirects, isFalse);
        return http.StreamedResponse(
          body(),
          200,
          headers: {
            'content-length': '$declared',
            'content-type': 'application/x-git-packed-objects',
          },
        );
      });
      addTearDown(client.close);
      final streamed = StoreApi(
        CloudApi(client: client, origin: origin, sessions: sessions),
      );
      Future<CloudApiResult<String>> download() => streamed.downloadReleasePack(
        channel: selected,
        release: StoreRelease.fromJson(source),
        path: path,
      );

      expect(await download(), isA<ApiPackTooLarge>());
      expect(read, 0);
      expect(await File(path).exists(), isFalse);
      declared = 3;
      expect(await download(), isA<ApiDigestMismatch>());
      expect(read, 1);
      expect(await File(path).exists(), isFalse);
      source['pack'] = {
        'sha256': digest.value,
        'size': CloudApi.maxPackBytes + 1,
      };
      expect(await download(), isA<ApiPackTooLarge>());
      expect(read, 1);
    },
  );

  group('Store Check', () {
    late InMemorySyncStateStore state;
    late List<InstalledStoreSkill> installed;
    late Map<InstalledStoreSkill, StoreSkillCheck> results;
    late StoreCheck check;

    setUp(() {
      state = InMemorySyncStateStore();
      installed = [];
      results = {};
      check = StoreCheck(
        api: api,
        appVersion: '1.9.0',
        installedSkills: () async => installed,
        readCursor: state.storeCursor,
        writeCursor: state.setStoreCursor,
        onResults: results.addAll,
      );
    });

    void install(String id) {
      addChannel(id);
      installed.add((channelId: id, releaseId: 'old'));
    }

    test(
      'baseline reports all statuses and catches up through multiple pages',
      () async {
        for (final id in [
          'current',
          'newer',
          'withdrawn',
          'gone',
          'schema',
          'version',
          'older',
        ]) {
          install(id);
        }
        final current = installed.first;
        installed.add((channelId: current.channelId, releaseId: 'other'));
        service.storeReleases[('current', 'other')] = release(
          'current',
          'other',
          1,
        );
        service.storeChannels.remove('gone');
        service.storeReleases[('withdrawn', 'old')] = release(
          'withdrawn',
          'old',
          1,
          withdrawn: true,
        );
        for (final id in ['newer', 'withdrawn', 'schema', 'version', 'older']) {
          final next = release(
            id,
            'new',
            id == 'older' ? 1 : 2,
            schema: id == 'schema' ? 2 : 1,
            minAppVersion: id == 'version' ? '1.10.0' : null,
          );
          service.storeChannels[id] = channel(id, next, version: 2);
          changed(id, 2);
        }
        changed('uninstalled', 1);
        service.storeFeedPageSize = 2;
        expect((await check.check()).succeeded, isTrue);
        expect(await state.storeCursor(), '6');
        expect(results.values.map((value) => value.status), [
          StoreSkillStatus.upToDate,
          StoreSkillStatus.upToDate,
          StoreSkillStatus.updateAvailable,
          StoreSkillStatus.installedReleaseWithdrawn,
          StoreSkillStatus.channelGone,
          StoreSkillStatus.needsNewerApp,
          StoreSkillStatus.needsNewerApp,
          StoreSkillStatus.upToDate,
        ]);
        expect(
          results[(channelId: 'newer', releaseId: 'old')]?.update?.releaseId,
          'new',
        );
        expect(
          requests
              .where((r) => r.url.path.endsWith('/changes'))
              .map((r) => r.url.queryParameters['after']),
          [null, '2', '4'],
        );
        expect(
          requests.any(
            (r) =>
                r.url.path.contains('uninstalled') ||
                r.url.path.endsWith('/pack') ||
                r.headers.containsKey('authorization'),
          ),
          isFalse,
        );
      },
    );

    test('idle with installations costs one request and empty installations cost zero', () async {
      expect((await check.check()).succeeded, isTrue);
      expect(requests, isEmpty);
      install('current');
      await state.setStoreCursor('0');
      expect((await check.check()).succeeded, isTrue);
      expect(requests.single.url.path, '/v0/store/changes');
      expect(results, isEmpty);
    });

    test(
      'expired cursor reads installed Channels before replaying the feed',
      () async {
        install('current');
        changed('current', 1);
        await state.setStoreCursor('0');
        service.storeFeedFloor = 1;
        expect((await check.check()).succeeded, isTrue);
        expect(
          requests.map((r) => (r.url.path, r.url.queryParameters['after'])),
          [
            ('/v0/store/changes', '0'),
            ('/v0/store/channels/current', null),
            ('/v0/store/changes', null),
          ],
        );
        expect(await state.storeCursor(), '1');
        expect(results.values.single.status, StoreSkillStatus.upToDate);
      },
    );

    test(
      'a failed Channel read keeps its feed change available to retry',
      () async {
        install('current');
        changed('current', 1);
        await state.setStoreCursor('0');
        const delay = Duration(minutes: 6);
        service.failNext(path: '/v0/store/channels/current', retryAfter: delay);
        final failed = await check.check();
        expect(failed.succeeded, isFalse);
        expect(failed.retryAfter, delay);
        expect(await state.storeCursor(), '0');
        expect(results, isEmpty);
        expect((await check.check()).succeeded, isTrue);
        expect(await state.storeCursor(), '1');
        expect(results.values.single.status, StoreSkillStatus.upToDate);
      },
    );

    test('scheduler checks at launch and foreground and honors interval and backoff', () {
      fakeAsync((time) {
        install('current');
        check.scheduler.start();
        time.flushMicrotasks();
        expect(requests, hasLength(2));
        time.elapse(const Duration(minutes: 29));
        expect(requests, hasLength(2));
        check.scheduler.onForeground();
        time.flushMicrotasks();
        expect(requests, hasLength(3));
        service.failNext(path: '/v0/store/changes', afterCommit: true);
        time.elapse(const Duration(minutes: 30));
        expect(requests, hasLength(4));
        time.elapse(const Duration(minutes: 1));
        expect(requests, hasLength(4));
        service.retryAfter = const Duration(minutes: 45);
        time.elapse(const Duration(minutes: 3));
        expect(requests, hasLength(5));
        time.elapse(const Duration(minutes: 42));
        expect(requests, hasLength(5));
        time.elapse(const Duration(minutes: 3));
        expect(requests, hasLength(6));
        check.scheduler.stop();
      });
    });
  });
}

T _ok<T>(CloudApiResult<T> result) => (result as CloudApiSuccess<T>).value;
