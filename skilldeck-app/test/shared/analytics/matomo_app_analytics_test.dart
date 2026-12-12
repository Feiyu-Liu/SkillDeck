import 'package:flutter_test/flutter_test.dart';
import 'package:matomo_tracker/matomo_tracker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skills_manager/shared/analytics/app_analytics.dart';
import 'package:skills_manager/shared/analytics/matomo_app_analytics.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppAnalytics analytics;
  final tracker = MatomoTracker.instance;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'SkillDeck',
      packageName: 'test.skilldeck',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    analytics = await MatomoAppAnalytics.create(
      configuration: const MatomoAnalyticsConfiguration(
        url: 'https://analytics.invalid/matomo.php',
        siteId: '1',
      ),
      platform: 'macos',
      enabled: true,
      diagnostics: AppDiagnostics.disabled(),
    );
    expect(analytics, isA<MatomoAppAnalytics>());
  });
  tearDownAll(() => analytics.dispose());
  tearDown(() => tracker.dropActions());

  test(
    'off drops pending actions and wins over an unfinished enable',
    () async {
      await analytics.setEnabled(true);
      analytics.track(const AppAnalyticsEvent.appStarted());
      expect(tracker.queue, hasLength(1));
      final off = analytics.setEnabled(false);
      expect(tracker.queue, isEmpty);
      await off;
      analytics.track(const AppAnalyticsEvent.appStarted());
      expect(tracker.queue, isEmpty);

      final enabling = analytics.setEnabled(true);
      await analytics.setEnabled(false);
      await enabling;
      expect(tracker.optOut, isTrue);
      analytics.track(const AppAnalyticsEvent.appStarted());
      expect(tracker.queue, isEmpty);
    },
  );

  test('rapid off then on accepts new events again', () async {
    final disabling = analytics.setEnabled(false);
    await analytics.setEnabled(true);
    await disabling;
    expect(tracker.optOut, isFalse);
    analytics.track(const AppAnalyticsEvent.appStarted());
    expect(tracker.queue, hasLength(1));
  });

  test('requires a site id and an HTTP endpoint', () {
    expect(
      const MatomoAnalyticsConfiguration(
        url: 'https://analytics.example.com/matomo.php',
        siteId: '1',
      ).isValid,
      isTrue,
    );
    expect(
      const MatomoAnalyticsConfiguration(url: '', siteId: '1').isValid,
      isFalse,
    );
    expect(
      const MatomoAnalyticsConfiguration(
        url: 'file:///tmp/matomo',
        siteId: '1',
      ).isValid,
      isFalse,
    );
  });
}
