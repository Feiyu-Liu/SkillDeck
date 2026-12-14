import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skills_manager/features/settings/data/app_settings_store.dart';
import 'package:skills_manager/shared/analytics/app_analytics.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

final class AnalyticsPreferenceStore {
  AnalyticsPreferenceStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  static const preferenceKey = 'agent_skills.analytics_enabled';
  static const defaultEnabled = true;
  static const legacySettingsField = 'analyticsEnabled';

  final SharedPreferencesAsync _preferences;

  Future<bool> read() async {
    try {
      final stored = await _preferences.getBool(preferenceKey);
      if (stored != null) return stored;
      if (!await _legacyOptedOut()) return defaultEnabled;
      // Carry an opt-out from the old Settings field into this key, so the
      // user is not counted again after the old field stopped being read.
      try {
        await _preferences.setBool(preferenceKey, false);
      } on Object {
        // Still off for this launch; the next launch migrates again.
      }
      return false;
    } on Object {
      // Privacy wins for this launch when the preference cannot be read.
      return false;
    }
  }

  /// Whether the App Settings JSON still holds the old `analyticsEnabled:
  /// false`. Unreadable or malformed settings count as no opt-out.
  Future<bool> _legacyOptedOut() async {
    try {
      final raw = await _preferences.getString(
        SharedPreferencesAppSettingsStore.preferenceKey,
      );
      if (raw == null) return false;
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded[legacySettingsField] == false;
    } on Object {
      return false;
    }
  }

  Future<void> write(bool enabled) =>
      _preferences.setBool(preferenceKey, enabled);
}

({bool available, bool enabled}) initialAnalyticsState({
  required bool isStaging,
  required bool? launchOverride,
  required bool hasMatomoConfiguration,
  required bool preferenceEnabled,
}) {
  final available =
      !isStaging && (launchOverride ?? true) && hasMatomoConfiguration;
  return (available: available, enabled: available && preferenceEnabled);
}

final analyticsPreferenceStoreProvider = Provider<AnalyticsPreferenceStore>(
  (ref) => AnalyticsPreferenceStore(),
);

final initialAnalyticsPreferenceProvider = Provider<bool>(
  (ref) => AnalyticsPreferenceStore.defaultEnabled,
);

/// Whether the build can send analytics at all, independently of the user's
/// stored preference.
final analyticsAvailableProvider = Provider<bool>((ref) => false);

final analyticsPreferenceProvider =
    NotifierProvider<AnalyticsPreferenceController, bool>(
      AnalyticsPreferenceController.new,
    );

final class AnalyticsPreferenceController extends Notifier<bool> {
  Future<bool> _pendingWrite = Future.value(true);

  @override
  bool build() => ref.read(initialAnalyticsPreferenceProvider);

  Future<bool> select(bool enabled) {
    state = enabled;
    final analytics = ref.read(appAnalyticsProvider);
    final available = ref.read(analyticsAvailableProvider);
    if (!enabled || available) {
      // Apply the runtime choice before waiting for persistence.
      unawaited(analytics.setEnabled(enabled));
    }

    final store = ref.read(analyticsPreferenceStoreProvider);
    final diagnostics = ref.read(appDiagnosticsProvider);
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await store.write(enabled);
        return true;
      } on Object {
        diagnostics.info('analytics.preference.persist_failed');
        return false;
      }
    });
    return _pendingWrite;
  }
}
