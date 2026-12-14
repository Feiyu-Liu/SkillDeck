import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_manager/features/settings/data/app_settings_store.dart';
import 'package:skills_manager/features/settings/presentation/view_models/analytics_preference.dart';
import 'package:skills_manager/shared/analytics/app_analytics.dart';

import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

import '../../../../support/recording_app_analytics.dart';

void main() {
  final original = SharedPreferencesAsyncPlatform.instance;
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  tearDown(() => SharedPreferencesAsyncPlatform.instance = original);

  test('missing defaults on and stored off survives restart', () async {
    final store = AnalyticsPreferenceStore();
    expect(await store.read(), isTrue);
    await store.write(false);
    expect(
      await SharedPreferencesAsync().getBool('agent_skills.analytics_enabled'),
      isFalse,
    );
    expect(await AnalyticsPreferenceStore().read(), isFalse);
  });

  test('read error defaults off without overwriting storage', () async {
    final preferences = SharedPreferencesAsync();
    const key = AnalyticsPreferenceStore.preferenceKey;
    await preferences.setString(key, 'invalid');
    expect(await AnalyticsPreferenceStore().read(), isFalse);
    expect(await preferences.getString(key), 'invalid');
  });

  group('legacy Settings opt-out', () {
    const key = AnalyticsPreferenceStore.preferenceKey;
    Future<void> legacy(Object? analyticsEnabled) =>
        SharedPreferencesAsync().setString(
          SharedPreferencesAppSettingsStore.preferenceKey,
          jsonEncode({
            'version': 1,
            'localePreference': 'system',
            'analyticsEnabled': ?analyticsEnabled,
          }),
        );

    test('an old opt-out is kept off and moved to the new key', () async {
      await legacy(false);
      expect(await AnalyticsPreferenceStore().read(), isFalse);
      expect(await SharedPreferencesAsync().getBool(key), isFalse);
      expect(await AnalyticsPreferenceStore().read(), isFalse);
    });

    test('an old opt-in or no old field keeps the default', () async {
      for (final value in [true, null]) {
        await SharedPreferencesAsync().clear();
        await legacy(value);
        expect(await AnalyticsPreferenceStore().read(), isTrue);
        expect(await SharedPreferencesAsync().getBool(key), isNull);
      }
    });

    test('the new key wins over the old field', () async {
      await legacy(false);
      await SharedPreferencesAsync().setBool(key, true);
      expect(await AnalyticsPreferenceStore().read(), isTrue);
    });

    test('malformed old settings count as no opt-out', () async {
      await SharedPreferencesAsync().setString(
        SharedPreferencesAppSettingsStore.preferenceKey,
        '{not json',
      );
      expect(await AnalyticsPreferenceStore().read(), isTrue);
    });

    test('a failed migration write still reads off', () async {
      await legacy(false);
      final store = AnalyticsPreferenceStore(
        preferences: _OffWriteFailsPreferences(),
      );
      expect(await store.read(), isFalse);
      expect(await SharedPreferencesAsync().getBool(key), isNull);
    });
  });

  test('only available launches with preference on allow appStarted', () {
    for (final staging in [false, true]) {
      for (final override in [false, true, null]) {
        for (final configured in [false, true]) {
          for (final preference in [false, true]) {
            final result = initialAnalyticsState(
              isStaging: staging,
              launchOverride: override,
              hasMatomoConfiguration: configured,
              preferenceEnabled: preference,
            );
            final blocked = staging || override == false || !configured;
            expect(result.available, !blocked);
            expect(result.enabled, blocked ? false : preference);
          }
        }
      }
    }
  });

  final analytics = RecordingAppAnalytics();
  final logs = <String>[];
  ProviderContainer containerFor({
    required bool available,
    SharedPreferencesAsync? preferences,
  }) {
    analytics.enabledValues.clear();
    logs.clear();
    final container = ProviderContainer(
      overrides: [
        analyticsPreferenceStoreProvider.overrideWithValue(
          AnalyticsPreferenceStore(preferences: preferences),
        ),
        initialAnalyticsPreferenceProvider.overrideWithValue(false),
        analyticsAvailableProvider.overrideWithValue(available),
        appAnalyticsProvider.overrideWithValue(analytics),
        appDiagnosticsProvider.overrideWithValue(
          AppDiagnostics.debug(writer: logs.add),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('unavailable builds persist on without enabling the tracker', () async {
    final container = containerFor(available: false);
    expect(container.read(analyticsPreferenceProvider), isFalse);
    expect(
      await container.read(analyticsPreferenceProvider.notifier).select(true),
      isTrue,
    );
    expect(analytics.enabledValues, isEmpty);
    expect(await AnalyticsPreferenceStore().read(), isTrue);
    expect(
      await SharedPreferencesAsync().getBool(
        AnalyticsPreferenceStore.preferenceKey,
      ),
      isTrue,
    );
  });

  test('off applies immediately even if saving fails', () async {
    final container = containerFor(
      available: true,
      preferences: _FailingPreferences(),
    );
    final controller = container.read(analyticsPreferenceProvider.notifier);
    expect(await controller.select(true), isTrue);
    final result = controller.select(false);
    expect(analytics.enabledValues, [true, false]);
    expect(container.read(analyticsPreferenceProvider), isFalse);
    expect(await result, isFalse);
    expect(container.read(analyticsPreferenceProvider), isFalse);
    expect(logs.single, contains('analytics.preference.persist_failed'));
    expect(logs.single, isNot(contains('sensitive')));
    expect(await controller.select(true), isTrue);
  });

  test('rapid toggles serialize writes but not runtime changes', () async {
    final preferences = _DelayedPreferences();
    final container = containerFor(available: true, preferences: preferences);
    final controller = container.read(analyticsPreferenceProvider.notifier);
    final first = controller.select(true);
    final last = controller.select(false);
    expect(analytics.enabledValues, [true, false]);
    await pumpEventQueue();
    expect(preferences.writes, [true]);
    preferences.release.complete();
    expect(await first, isTrue);
    expect(await last, isTrue);
    expect(preferences.writes, [true, false]);
    expect(await AnalyticsPreferenceStore().read(), isFalse);
  });
}

final class _DelayedPreferences extends SharedPreferencesAsync {
  final writes = <bool>[];
  final release = Completer<void>();

  @override
  Future<void> setBool(String key, bool value) async {
    writes.add(value);
    if (writes.length == 1) await release.future;
    await super.setBool(key, value);
  }
}

final class _FailingPreferences extends SharedPreferencesAsync {
  @override
  Future<void> setBool(String key, bool value) async {
    if (!value) throw StateError('sensitive');
    await super.setBool(key, value);
  }
}

final class _OffWriteFailsPreferences extends SharedPreferencesAsync {
  @override
  Future<void> setBool(String key, bool value) async {
    throw StateError('write failed');
  }
}
