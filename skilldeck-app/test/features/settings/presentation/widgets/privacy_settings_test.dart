import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_manager/features/settings/presentation/view_models/analytics_preference.dart';
import 'package:skills_manager/features/settings/presentation/widgets/privacy_settings.dart';
import 'package:skills_manager/l10n/l10n.dart';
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

  late RecordingAppAnalytics analytics;

  Future<void> pump(
    WidgetTester tester, {
    bool initial = true,
    SharedPreferencesAsync? preferences,
  }) async {
    analytics = RecordingAppAnalytics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          analyticsPreferenceStoreProvider.overrideWithValue(
            AnalyticsPreferenceStore(preferences: preferences),
          ),
          initialAnalyticsPreferenceProvider.overrideWithValue(initial),
          analyticsAvailableProvider.overrideWithValue(true),
          appAnalyticsProvider.overrideWithValue(analytics),
          appDiagnosticsProvider.overrideWithValue(AppDiagnostics.disabled()),
        ],
        child: const CupertinoApp(
          locale: Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SingleChildScrollView(child: PrivacySettingsGroup()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('turning the switch off stops analytics and is saved', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Share Anonymous Usage Statistics'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-analytics-switch')));
    await tester.pumpAndSettle();

    expect(analytics.enabledValues, [false]);
    expect(await AnalyticsPreferenceStore().read(), isFalse);
    expect(
      find.byKey(const Key('settings-analytics-save-failed')),
      findsNothing,
    );
  });

  testWidgets('a failed save is reported and cleared by the next save', (
    tester,
  ) async {
    await pump(tester, preferences: _OffFailsPreferences());

    await tester.tap(find.byKey(const Key('settings-analytics-switch')));
    await tester.pumpAndSettle();

    expect(analytics.enabledValues, [false]);
    expect(
      find.byKey(const Key('settings-analytics-save-failed')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('settings-analytics-switch')));
    await tester.pumpAndSettle();

    expect(analytics.enabledValues, [false, true]);
    expect(
      find.byKey(const Key('settings-analytics-save-failed')),
      findsNothing,
    );
  });
}

final class _OffFailsPreferences extends SharedPreferencesAsync {
  @override
  Future<void> setBool(String key, bool value) async {
    if (!value) throw StateError('write failed');
    await super.setBool(key, value);
  }
}
