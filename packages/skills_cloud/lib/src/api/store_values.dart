import 'cloud_values.dart';

enum StoreTier { free, pro }

enum StoreReleaseState { available, withdrawn }

enum StoreMediaKind { image, video }

enum BillingPlanStatus { none, active, pastDue, canceled }

final class BillingAccount {
  BillingAccount.fromJson(Object? value) : this._(jsonObject(value));

  BillingAccount._(Map<String, Object?> json)
    : plan = nullableString(json['plan']),
      status = BillingPlanStatus.values.byName(jsonString(json['status'])),
      entitlements = List.unmodifiable(
        jsonList(json['entitlements']).map(jsonString),
      );

  final String? plan;
  final BillingPlanStatus status;
  final List<String> entitlements;
}

final class StoreChannel {
  StoreChannel.fromJson(Object? value) : this._(jsonObject(value));

  StoreChannel._(Map<String, Object?> json)
    : channelId = storeId(jsonString(json['channelId'])),
      slug = storeSlug(jsonString(json['slug'])),
      tier = StoreTier.values.byName(jsonString(json['tier'])),
      version = positive(json['version']),
      listing = StoreListing.fromJson(json['listing']),
      latest = json['latest'] == null
          ? null
          : StoreReleaseSummary.fromJson(json['latest']),
      updatedAt = DateTime.parse(jsonString(json['updatedAt']));

  final String channelId, slug;
  final StoreTier tier;
  final int version;
  final StoreListing listing;
  final StoreReleaseSummary? latest;
  final DateTime updatedAt;
}

final class StoreListing {
  StoreListing.fromJson(Object? value) : this._(jsonObject(value));

  StoreListing._(Map<String, Object?> json)
    : listed = json['listed'] as bool,
      rank = json['rank'] as int,
      categories = List.unmodifiable(
        jsonList(json['categories']).map(jsonString),
      ),
      locales = Map.unmodifiable(
        jsonObject(json['locales']).map(
          (locale, value) => MapEntry(locale, StoreListingText.fromJson(value)),
        ),
      ),
      media = List.unmodifiable(
        jsonList(json['media']).map(StoreMedia.fromJson),
      );

  final bool listed;
  final int rank;
  final List<String> categories;
  final Map<String, StoreListingText> locales;
  final List<StoreMedia> media;
}

final class StoreListingText {
  StoreListingText.fromJson(Object? value) : this._(jsonObject(value));

  StoreListingText._(Map<String, Object?> json)
    : title = jsonString(json['title']),
      summary = jsonString(json['summary']),
      body = jsonString(json['body']);

  final String title, summary, body;
}

final class StoreMedia {
  StoreMedia.fromJson(Object? value) : this._(jsonObject(value));

  StoreMedia._(Map<String, Object?> json)
    : sha256 = PackDigest(jsonString(json['sha256'])),
      kind = StoreMediaKind.values.byName(jsonString(json['kind'])),
      alt = _localeText(json['alt']);

  final PackDigest sha256;
  final StoreMediaKind kind;
  final Map<String, String> alt;
}

final class StoreReleaseSummary {
  StoreReleaseSummary.fromJson(Object? value) : this._(jsonObject(value));

  StoreReleaseSummary._(Map<String, Object?> json)
    : releaseId = storeId(jsonString(json['releaseId'])),
      version = jsonString(json['version']),
      commit = jsonString(json['commit']),
      manifest = StoreReleaseManifest.fromJson(json['manifest']),
      state = StoreReleaseState.values.byName(jsonString(json['state'])),
      publishedAt = DateTime.parse(jsonString(json['publishedAt'])) {
    revision(commit);
  }

  final String releaseId, version, commit;
  final StoreReleaseManifest manifest;
  final StoreReleaseState state;
  final DateTime publishedAt;
}

final class StoreRelease {
  StoreRelease.fromJson(Object? value) : this._(jsonObject(value));

  StoreRelease._(Map<String, Object?> json)
    : summary = StoreReleaseSummary._(json),
      channelId = storeId(jsonString(json['channelId'])),
      pack = _blob(json['pack']),
      archive = _blob(json['archive']),
      files = List.unmodifiable(
        jsonList(json['files']).map((value) {
          final file = jsonObject(value);
          return (path: jsonString(file['path']), size: _size(file['size']));
        }),
      ),
      notes = _localeText(json['notes']),
      withdrawnAt = json['withdrawnAt'] == null
          ? null
          : DateTime.parse(jsonString(json['withdrawnAt']));

  final StoreReleaseSummary summary;
  final String channelId;
  final ({PackDigest sha256, int size}) pack, archive;
  final List<({String path, int size})> files;
  final Map<String, String> notes;
  final DateTime? withdrawnAt;
}

final class StoreReleaseManifest {
  StoreReleaseManifest.fromJson(Object? value) : this._(jsonObject(value));

  StoreReleaseManifest._(Map<String, Object?> json)
    : schema = positive(json['schema']),
      name = jsonString(json['name']),
      tree = jsonString(json['tree']),
      entitlement = nullableString(json['entitlement']),
      minAppVersion = nullableString(json['minAppVersion']) {
    revision(tree);
    if (minAppVersion case final minimum?) _version(minimum);
  }

  final int schema;
  final String name, tree;
  final String? entitlement, minAppVersion;

  bool get needsNewerSchema => schema > 1;

  bool needsNewerApp(String appVersion) {
    if (needsNewerSchema) return true;
    final minimum = minAppVersion;
    if (minimum == null) return false;
    final required = _version(minimum);
    final installed = _version(appVersion);
    for (var i = 0; i < required.core.length; i++) {
      if (required.core[i] != installed.core[i]) {
        return required.core[i] > installed.core[i];
      }
    }
    return _comparePrerelease(installed.prerelease, required.prerelease) < 0;
  }
}

final class StoreChangePage {
  StoreChangePage.fromJson(Object? value) : this._(jsonObject(value));

  StoreChangePage._(Map<String, Object?> json)
    : entries = List.unmodifiable([
        for (final entry in jsonList(json['entries']).map(jsonObject))
          if (entry['kind'] == 'channel')
            FeedEntry(
              kind: 'channel',
              id: storeId(jsonString(entry['id'])),
              version: positive(entry['version']),
            ),
      ]),
      cursor = jsonString(json['cursor']),
      more = json['more'] as bool;

  final List<FeedEntry> entries;
  final String cursor;
  final bool more;
}

Map<String, String> _localeText(Object? value) => Map.unmodifiable(
  jsonObject(value).map((locale, text) => MapEntry(locale, jsonString(text))),
);

({PackDigest sha256, int size}) _blob(Object? value) {
  final json = jsonObject(value);
  return (
    sha256: PackDigest(jsonString(json['sha256'])),
    size: _size(json['size']),
  );
}

int _size(Object? value) {
  if (value is! int || value < 0) throw const FormatException('cloud_protocol');
  return value;
}

({List<int> core, String? prerelease}) _version(String value) {
  final match = RegExp(
    r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z.-]+)?$',
  ).matchAsPrefix(value);
  if (match == null || match.end != value.length) {
    throw const FormatException('cloud_protocol');
  }
  return (
    core: [for (var i = 1; i <= 3; i++) int.parse(match[i]!)],
    prerelease: match[4],
  );
}

int _comparePrerelease(String? left, String? right) {
  if (left == right) return 0;
  if (left == null) return 1;
  if (right == null) return -1;
  final a = left.split('.'), b = right.split('.');
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] == b[i]) continue;
    final x = int.tryParse(a[i]), y = int.tryParse(b[i]);
    if (x != null) return y == null ? -1 : x.compareTo(y);
    return y != null ? 1 : a[i].compareTo(b[i]);
  }
  return a.length.compareTo(b.length);
}

final _storeId = RegExp(r'[A-Za-z0-9_-]{1,64}');
final _storeSlug = RegExp(r'[a-z][a-z0-9-]{2,63}');

String storeId(String value) {
  if (_storeId.matchAsPrefix(value)?.end != value.length) {
    throw ArgumentError('Invalid Store identifier');
  }
  return value;
}

String storeSlug(String value) {
  if (_storeSlug.matchAsPrefix(value)?.end != value.length) {
    throw ArgumentError('Invalid Store slug');
  }
  return value;
}
