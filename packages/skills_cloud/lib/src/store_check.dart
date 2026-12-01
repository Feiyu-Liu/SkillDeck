import 'api/cloud_api.dart';
import 'api/cloud_result.dart';
import 'api/store_values.dart';
import 'feed_check_scheduler.dart';

typedef InstalledStoreSkill = ({String channelId, String releaseId});

enum StoreSkillStatus {
  upToDate,
  updateAvailable,
  installedReleaseWithdrawn,
  channelGone,
  needsNewerApp,
}

typedef StoreSkillCheck = ({
  StoreSkillStatus status,
  StoreReleaseSummary? update,
});

/// A Device's public Store Change Feed check. The caller provides its current
/// installations and persists its cursor alongside the other Device state.
final class StoreCheck {
  StoreCheck({
    required this.api,
    required this.appVersion,
    required this.installedSkills,
    required this.readCursor,
    required this.writeCursor,
    required this.onResults,
  });

  final StoreApi api;
  final String appVersion;
  final Future<Iterable<InstalledStoreSkill>> Function() installedSkills;
  final Future<String?> Function() readCursor;
  final Future<void> Function(String cursor) writeCursor;

  /// Receives results for the installed Skills observed by a successful check.
  /// An empty feed produces no status changes.
  final void Function(Map<InstalledStoreSkill, StoreSkillCheck>) onResults;

  late final FeedCheckScheduler scheduler = FeedCheckScheduler(
    check: check,
    interval: const Duration(minutes: 30),
  );

  /// The scheduler serializes checks. A direct caller must do the same.
  Future<FeedCheckResult> check() async {
    final byChannel = <String, Set<InstalledStoreSkill>>{};
    for (final skill in await installedSkills()) {
      (byChannel[skill.channelId] ??= {}).add(skill);
    }
    if (byChannel.isEmpty) return const FeedCheckResult.success();

    final results = <InstalledStoreSkill, StoreSkillCheck>{};
    final versions = <String, int>{};
    var timing = const FeedCheckResult.success();
    void observe(CloudApiResult<Object> response) {
      if (response is CloudApiSuccess<Object>) {
        timing = timing.followedBy(
          FeedCheckResult.success(retryAfter: response.retryAfter),
        );
      } else if (response is ApiUnavailable) {
        timing = timing.followedBy(
          FeedCheckResult.failure(retryAfter: response.retryAfter),
        );
      }
    }

    Future<bool> read(String id) async {
      final channel = await api.readChannel(id);
      observe(channel);
      if (channel is ApiNotFound) {
        versions.remove(id);
        for (final skill in byChannel[id]!) {
          results[skill] = (status: StoreSkillStatus.channelGone, update: null);
        }
        return true;
      }
      if (channel is! CloudApiSuccess<StoreChannel>) return false;
      for (final skill in byChannel[id]!) {
        final latest = channel.value.latest;
        if (latest?.releaseId == skill.releaseId) {
          results[skill] = (status: StoreSkillStatus.upToDate, update: null);
          continue;
        }
        final release = await api.readRelease(id, skill.releaseId);
        observe(release);
        if (release is! CloudApiSuccess<StoreRelease>) return false;
        final installed = release.value.summary;
        final StoreSkillCheck result;
        if (installed.state == StoreReleaseState.withdrawn) {
          result = (
            status: StoreSkillStatus.installedReleaseWithdrawn,
            update: null,
          );
        } else if (latest != null &&
            latest.publishedAt.isAfter(installed.publishedAt)) {
          result = latest.manifest.needsNewerApp(appVersion)
              ? (status: StoreSkillStatus.needsNewerApp, update: null)
              : (status: StoreSkillStatus.updateAvailable, update: latest);
        } else {
          result = (status: StoreSkillStatus.upToDate, update: null);
        }
        results[skill] = result;
      }
      versions[id] = channel.value.version;
      return true;
    }

    FeedCheckResult failure() =>
        FeedCheckResult.failure(retryAfter: timing.retryAfter);

    final saved = await readCursor();
    var cursor = saved;
    var rebaseline = cursor == null;
    var restarted = rebaseline;
    while (true) {
      if (rebaseline) {
        versions.clear();
        for (final id in byChannel.keys) {
          if (!await read(id)) return failure();
        }
        rebaseline = false;
      }
      final response = await api.checkFeed(after: cursor);
      observe(response);
      if (response is ApiCursorExpired && !restarted) {
        // Recover once. A second expiry during replay belongs to the next check.
        restarted = true;
        results.clear();
        cursor = null;
        rebaseline = true;
        continue;
      }
      if (response is! CloudApiSuccess<StoreChangePage>) return failure();

      final page = response.value;
      if (page.more && page.cursor == cursor) return failure();
      for (final entry in page.entries) {
        if (byChannel.containsKey(entry.id) &&
            entry.version > (versions[entry.id] ?? 0) &&
            !await read(entry.id)) {
          return failure();
        }
      }
      cursor = page.cursor;
      if (!page.more) break;
    }

    if (results.isNotEmpty) onResults(Map.unmodifiable(results));
    if (cursor != saved) await writeCursor(cursor);
    return timing;
  }
}
