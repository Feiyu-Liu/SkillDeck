import 'cloud_values.dart';

enum StoreTier { free, pro }

enum StoreReleaseState { available, withdrawn }

enum StoreMediaKind { image, video, html }

enum BillingPlanStatus { none, active, pastDue, canceled }

final class BillingAccount {
  BillingAccount.fromJson(Object? value) : this._(jsonObject(value));

  BillingAccount._(Map<String, Object?> json)
    : syncUsedBytes = json['syncUsedBytes'] as int?,
      syncLimitBytes = json['syncLimitBytes'] as int?,
      plan = nullableString(json['plan']),
      status = BillingPlanStatus.values.byName(jsonString(json['status'])),
      entitlements = List.unmodifiable(
        jsonList(json['entitlements']).map(jsonString),
      );

  final int? syncUsedBytes;
  final int? syncLimitBytes;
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
      category = nullableString(json['category']),
      subcategory = nullableString(json['subcategory']),
      browseAs = nullableString(json['browseAs']),
      agents = _strings(json, 'agents'),
      connectors = _optionalList(json, 'connectors', StoreConnector.fromJson),
      usesCredits = json.containsKey('usesCredits')
          ? json['usesCredits'] as bool
          : false,
      locales = Map.unmodifiable(
        jsonObject(json['locales']).map(
          (locale, value) => MapEntry(locale, StoreListingText.fromJson(value)),
        ),
      ),
      media = _readMedia(jsonList(json['media'])),
      templates = _readTemplates(json);

  final bool listed;
  final int rank;
  final String? category, subcategory, browseAs;
  final List<String> agents;
  final List<StoreConnector> connectors;
  final bool usesCredits;
  final List<StoreTemplate> templates;
  final Map<String, StoreListingText> locales;
  final List<StoreMedia> media;

  StoreMedia? mediaForRole(String role, String locale) {
    StoreMedia? unlocalized;
    StoreMedia? english;
    for (final item in media) {
      if (item.role != role) continue;
      if (item.locale == locale) return item;
      if (item.locale == null) unlocalized ??= item;
      if (item.locale == 'en') english ??= item;
    }
    return unlocalized ?? english;
  }
}

List<StoreMedia> _readMedia(List<Object?> entries) => List.unmodifiable([
  for (final entry in entries)
    if (StoreMediaKind.values.asNameMap().containsKey(
      jsonObject(entry)['kind'],
    ))
      StoreMedia.fromJson(entry),
]);

List<StoreTemplate> _readTemplates(Map<String, Object?> json) {
  if (!json.containsKey('templates')) return const [];
  final unreadable = {
    for (final entry in jsonList(json['media']).map(jsonObject))
      if (!StoreMediaKind.values.asNameMap().containsKey(entry['kind']))
        entry['sha256'],
  };
  final templates = <StoreTemplate>[];
  for (final entry in jsonList(json['templates'])) {
    final template = jsonObject(entry);
    final digest = template['media'];
    if (digest is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
        unreadable.contains(digest)) {
      continue;
    }
    templates.add(StoreTemplate.fromJson(entry));
  }
  return List.unmodifiable(templates);
}

final class StoreConnector {
  StoreConnector.fromJson(Object? value) : this._(jsonObject(value));

  StoreConnector._(Map<String, Object?> json)
    : id = jsonString(json['id']),
      optional = json['optional'] as bool;

  final String id;
  final bool optional;
}

final class StoreTemplate {
  StoreTemplate.fromJson(Object? value) : this._(jsonObject(value));

  StoreTemplate._(Map<String, Object?> json)
    : id = jsonString(json['id']),
      media = PackDigest(jsonString(json['media'])),
      locales = Map.unmodifiable(
        jsonObject(json['locales']).map(
          (locale, value) =>
              MapEntry(locale, jsonString(jsonObject(value)['title'])),
        ),
      );

  final String id;
  final PackDigest media;
  final Map<String, String> locales;
}

final class StoreListingText {
  StoreListingText.fromJson(Object? value) : this._(jsonObject(value));

  StoreListingText._(Map<String, Object?> json)
    : title = jsonString(json['title']),
      summary = jsonString(json['summary']),
      body = jsonString(json['body']),
      tags = _strings(json, 'tags'),
      sampleRun = json['sampleRun'] == null
          ? null
          : StoreSampleRun.fromJson(json['sampleRun']),
      examplePrompts = _strings(json, 'examplePrompts'),
      uses = _strings(json, 'uses'),
      access = _strings(json, 'access'),
      limitations = _strings(json, 'limitations');

  final String title, summary, body;
  final List<String> tags, examplePrompts, uses, access, limitations;
  final StoreSampleRun? sampleRun;
}

final class StoreSampleRun {
  StoreSampleRun.fromJson(Object? value) : this._(jsonObject(value));

  StoreSampleRun._(Map<String, Object?> json)
    : caption = jsonString(json['caption']),
      give = List.unmodifiable(jsonList(json['give']).map(jsonString)),
      steps = List.unmodifiable(jsonList(json['steps']).map(jsonString)),
      get = List.unmodifiable(jsonList(json['get']).map(jsonString));

  final String caption;
  final List<String> give, steps, get;
}

final class StoreMedia {
  StoreMedia.fromJson(Object? value) : this._(jsonObject(value));

  StoreMedia._(Map<String, Object?> json)
    : sha256 = PackDigest(jsonString(json['sha256'])),
      kind = StoreMediaKind.values.byName(jsonString(json['kind'])),
      role = jsonString(json['role']),
      poster = json['poster'] == null
          ? null
          : PackDigest(jsonString(json['poster'])),
      locale = nullableString(json['locale']),
      label = json['label'] == null ? null : _localeText(json['label']),
      alt = _localeText(json['alt']);

  final PackDigest sha256;
  final StoreMediaKind kind;
  final PackDigest? poster;
  final String role;
  final String? locale;
  final Map<String, String>? label;
  final Map<String, String> alt;
}

final class StoreReleaseSummary {
  StoreReleaseSummary.fromJson(Object? value) : this._(jsonObject(value));

  StoreReleaseSummary._(Map<String, Object?> json)
    : releaseId = storeId(jsonString(json['releaseId'])),
      version = jsonString(json['version']),
      commit = jsonString(json['commit']),
      license = nullableString(json['license']),
      manifest = StoreReleaseManifest.fromJson(json['manifest']),
      state = StoreReleaseState.values.byName(jsonString(json['state'])),
      publishedAt = DateTime.parse(jsonString(json['publishedAt'])) {
    revision(commit);
  }

  final String releaseId, version, commit;
  final String? license;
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

  String? get license => summary.license;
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

List<T> _optionalList<T>(
  Map<String, Object?> json,
  String key,
  T Function(Object?) parse,
) => json.containsKey(key)
    ? List.unmodifiable(jsonList(json[key]).map(parse))
    : const [];

List<String> _strings(Map<String, Object?> json, String key) =>
    _optionalList(json, key, jsonString);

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
