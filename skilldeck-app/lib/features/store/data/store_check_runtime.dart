import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:skills_cloud/cloud_file_io.dart';
import 'package:skills_cloud/skills_cloud.dart';

/// Owns the per-device cursor and the last observations for installed Releases.
final class StoreCheckRuntime {
  StoreCheckRuntime({
    required this.api,
    required this.origin,
    required this.appVersion,
    required this.stateFile,
  });

  final StoreApi api;
  final String origin;
  final Future<String> Function() appVersion;
  final Future<File> Function() stateFile;

  final _updates =
      StreamController<Map<InstalledStoreSkill, StoreSkillCheck>>.broadcast();
  Set<InstalledStoreSkill> _installed = {};
  Map<InstalledStoreSkill, StoreSkillCheck> _results = {};
  late final _scheduler = FeedCheckScheduler(
    check: () => _serialize(_check),
    interval: const Duration(minutes: 30),
  );
  Future<void> _tail = Future.value();
  int _generation = 0;
  bool _closed = false;
  Future<void>? _closing;

  Stream<Map<InstalledStoreSkill, StoreSkillCheck>> watch() =>
      Stream.multi((listener) {
        listener.add(_results);
        final subscription = _updates.stream.listen(
          listener.add,
          onDone: listener.close,
        );
        listener.onCancel = subscription.cancel;
      });

  void setInstalled(Set<InstalledStoreSkill> installed) {
    if (_closed ||
        (_installed.length == installed.length &&
            _installed.containsAll(installed))) {
      return;
    }
    final wasEmpty = _installed.isEmpty;
    _installed = Set.of(installed);
    _generation++;
    _publish({for (final item in installed) item: ?_results[item]});
    if (installed.isEmpty) {
      _scheduler.stop();
      unawaited(
        _serialize(() async {
          if (_installed.isNotEmpty) return;
          try {
            final file = await stateFile();
            if (_installed.isEmpty && await file.exists()) await file.delete();
          } on FileSystemException {
            // A later check prunes obsolete observations.
          }
        }).then<void>((_) {}, onError: (Object _) {}),
      );
    } else if (wasEmpty) {
      _scheduler.start();
    } else {
      _scheduler.onForeground();
    }
  }

  void onForeground() => _scheduler.onForeground();

  /// Checks the Store now, for an explicit press, and returns the latest
  /// observations, or `null` when the check could not complete.
  Future<Map<InstalledStoreSkill, StoreSkillCheck>?> checkNow() async {
    if (_closed) return null;
    final outcome = await _serialize(_check);
    return outcome.succeeded ? _results : null;
  }

  Future<T> _serialize<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<FeedCheckResult> _check() async {
    if (_closed || _installed.isEmpty) return const FeedCheckResult.success();
    final generation = _generation;
    final installed = Set<InstalledStoreSkill>.of(_installed);
    final file = await stateFile();
    final saved = await _read(file);
    if (_closed || generation != _generation) {
      return const FeedCheckResult.success();
    }
    final observations = {
      for (final item in installed) item: ?saved.results[item],
    };
    _publish(observations);
    String? cursor = observations.length == installed.length
        ? saved.cursor
        : null;
    final check = StoreCheck(
      api: api,
      appVersion: await appVersion(),
      installedSkills: () async => installed,
      readCursor: () async => cursor,
      writeCursor: (next) async {
        cursor = next;
      },
      onResults: observations.addAll,
    );
    final outcome = await check.check();
    if (!outcome.succeeded || _closed || generation != _generation) {
      return outcome;
    }
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'origin': origin,
          'cursor': cursor,
          'results': [
            for (final entry in observations.entries)
              {
                'channelId': entry.key.channelId,
                'releaseId': entry.key.releaseId,
                'status': entry.value.status.name,
                'update': _summaryJson(entry.value.update),
              },
          ],
        }),
        flush: true,
      );
      if (_closed || generation != _generation) {
        await temporary.delete();
        return outcome;
      }
      await retryWindowsFileOperation(() => temporary.rename(file.path));
    } on FileSystemException {
      try {
        await temporary.delete();
      } on FileSystemException {
        // A later check replaces the temporary file.
      }
      return const FeedCheckResult.failure();
    }
    if (!_closed && generation == _generation) _publish(observations);
    return outcome;
  }

  Future<({String? cursor, Map<InstalledStoreSkill, StoreSkillCheck> results})>
  _read(File file) async {
    try {
      if (await file.exists()) {
        final value =
            jsonDecode(await file.readAsString()) as Map<String, Object?>;
        if (value['origin'] == origin) {
          final results = <InstalledStoreSkill, StoreSkillCheck>{};
          for (final raw in value['results'] as List<Object?>) {
            final item = raw as Map<String, Object?>;
            results[(
              channelId: item['channelId'] as String,
              releaseId: item['releaseId'] as String,
            )] = (
              status: StoreSkillStatus.values.byName(item['status'] as String),
              update: item['update'] == null
                  ? null
                  : StoreReleaseSummary.fromJson(item['update']),
            );
          }
          return (cursor: value['cursor'] as String?, results: results);
        }
      }
    } on FileSystemException {
      // Rebuild the observations from the public feed.
    } on FormatException {
      // Rebuild the observations from the public feed.
    } on ArgumentError {
      // Rebuild the observations from the public feed.
    } on TypeError {
      // Rebuild the observations from the public feed.
    }
    return (
      cursor: null,
      results: const <InstalledStoreSkill, StoreSkillCheck>{},
    );
  }

  void _publish(Map<InstalledStoreSkill, StoreSkillCheck> value) {
    _results = Map.unmodifiable(value);
    _updates.add(_results);
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _scheduler.stop();
    await _tail;
    unawaited(_updates.close());
  }
}

Map<String, Object?>? _summaryJson(StoreReleaseSummary? summary) =>
    summary == null
    ? null
    : {
        'releaseId': summary.releaseId,
        'version': summary.version,
        'commit': summary.commit,
        'manifest': {
          'schema': summary.manifest.schema,
          'name': summary.manifest.name,
          'tree': summary.manifest.tree,
          'entitlement': summary.manifest.entitlement,
          'minAppVersion': summary.manifest.minAppVersion,
        },
        'state': summary.state.name,
        'publishedAt': summary.publishedAt.toIso8601String(),
      };
