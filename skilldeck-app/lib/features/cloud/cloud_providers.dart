import 'dart:io';

import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/cloud/data/secure_cloud_session_store.dart';
import 'package:skills_manager/features/cloud/data/windows_cloud_client.dart';
import 'package:skills_manager/features/cloud/data/windows_system_proxy.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

/// Flip only after `integration_test/cloud_http_qualification_test.dart` passes
/// on Windows.
const windowsCloudQualified = false;

final cloudPlatformSupportedProvider = Provider<bool>(
  (ref) => Platform.isMacOS || (Platform.isWindows && windowsCloudQualified),
);

final cloudOriginDefineProvider = Provider<String>(
  (ref) => isStagingBuild
      ? stagingCloudOrigin
      : const String.fromEnvironment('SKILLDECK_CLOUD_ORIGIN'),
);

/// A valid origin on a supported platform is the single availability gate for Cloud.
final cloudOriginProvider = Provider<CloudServiceOrigin?>((ref) {
  if (!ref.watch(cloudPlatformSupportedProvider)) return null;
  try {
    return CloudServiceOrigin.parse(ref.watch(cloudOriginDefineProvider));
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
});

final cloudHttpClientProvider = Provider<http.Client?>((ref) {
  if (ref.watch(cloudOriginProvider) == null) return null;
  if (Platform.isWindows) return ref.watch(windowsCloudHttpClientProvider);
  final client = _NonRedirectingCloudClient(
    CupertinoClient.fromSessionConfiguration(
      URLSessionConfiguration.ephemeralSessionConfiguration(),
    ),
  );
  ref.onDispose(client.close);
  return client;
});

final windowsCloudProxyEnvironmentProvider = Provider<Map<String, String>>(
  (ref) => Platform.environment,
);

final windowsCloudProxySettingsProvider = Provider<WindowsInternetSettings?>(
  (ref) => readWindowsInternetSettings(),
);

final windowsCloudResponseInactivityProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 60),
);

final windowsCloudHttpClientProvider = Provider<http.Client>((ref) {
  final client = _NonRedirectingCloudClient(
    _windowsCloudClient(
      ref.watch(appDiagnosticsProvider),
      ref.watch(windowsCloudProxyEnvironmentProvider),
      ref.watch(windowsCloudProxySettingsProvider),
      ref.watch(windowsCloudResponseInactivityProvider),
    ),
  );
  ref.onDispose(client.close);
  return client;
});

final cloudSessionStoreProvider = Provider<CloudSessionStore>(
  (ref) => const SecureCloudSessionStore(),
);

final cloudSignInProvider = Provider<CloudSignIn?>((ref) {
  final origin = ref.watch(cloudOriginProvider);
  if (origin == null) return null;
  final client = ref.watch(cloudHttpClientProvider);
  if (client == null) return null;
  return CloudSignIn(
    origin: origin,
    client: client,
    store: ref.watch(cloudSessionStoreProvider),
  );
});

final cloudDeviceProvider = Provider<Future<CloudDevice> Function()>(
  (ref) => () async {
    if (Platform.isWindows) {
      final name = Platform.environment['COMPUTERNAME']?.trim();
      return CloudDevice(
        name: name == null || name.isEmpty ? Platform.localHostname : name,
        platform: CloudDevicePlatform.windows,
      );
    }
    final result = await Process.run('/usr/sbin/scutil', [
      '--get',
      'ComputerName',
    ]);
    if (result.exitCode != 0) {
      throw StateError('Cannot read the macOS computer name.');
    }
    return CloudDevice(
      name: result.stdout as String,
      platform: CloudDevicePlatform.macos,
    );
  },
);

http.Client _windowsCloudClient(
  AppDiagnostics diagnostics,
  Map<String, String> environment,
  WindowsInternetSettings? settings,
  Duration responseInactivity,
) {
  if (settings?.hasAutoConfig == true) {
    diagnostics.info('cloud.proxy.pac_unsupported');
  }
  return WindowsCloudClient(
    HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 15)
      ..findProxy = (url) =>
          resolveCloudProxy(url, environment: environment, settings: settings),
    responseInactivity: responseInactivity,
  );
}

/// Cloud requests must never forward a bearer token or device code.
final class _NonRedirectingCloudClient extends http.BaseClient {
  _NonRedirectingCloudClient(this._client);

  final http.Client _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.followRedirects = false;
    return _client.send(request);
  }

  @override
  void close() => _client.close();
}
