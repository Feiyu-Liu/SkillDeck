import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

const isStagingBuild = String.fromEnvironment('SKILLDECK_ENV') == 'staging';
const stagingBundleIdentifier = 'com.feiyuliu.skilldeck.staging';
const stagingCloudOrigin = 'https://cloud-staging.skilldeck.cc';
const stagingWebsiteOrigin = 'https://staging.skilldeck.cc';
const skillDeckWebsiteOrigin = isStagingBuild
    ? stagingWebsiteOrigin
    : 'https://skilldeck.cc';
// Windows secure storage uses DPAPI in the application support directory.
// The Runner's ProductName selects %APPDATA%\Feiyu Liu\SkillDeck Staging.
const stagingSecureStorage = FlutterSecureStorage(
  wOptions: WindowsOptions(useBackwardCompatibility: false),
  mOptions: MacOsOptions(
    accountName: 'skilldeck.staging',
    usesDataProtectionKeychain: false,
  ),
);

String? stagingHome({
  required bool staging,
  required bool isMacOS,
  required String? bundleIdentifier,
  required Map<String, String> environment,
  p.Context? paths,
}) {
  paths ??= p.context;
  if (isMacOS && staging != (bundleIdentifier == stagingBundleIdentifier)) {
    throw StateError('The staging build and macOS bundle must match.');
  }
  if (!staging) return null;
  final userHome =
      environment[paths.style == p.Style.windows ? 'USERPROFILE' : 'HOME'];
  if (userHome == null || !paths.isAbsolute(userHome)) {
    throw StateError('Staging requires an absolute user home.');
  }
  // Windows keeps the staging Agent home and Command Host under
  // %USERPROFILE%\.skilldeck-staging.
  return paths.join(userHome, '.skilldeck-staging');
}

String stagingAgentHome(
  String stagingRoot, {
  String override = const String.fromEnvironment(
    'SKILLDECK_STAGING_AGENT_HOME',
  ),
}) {
  if (override.isEmpty) return p.join(stagingRoot, 'agents');
  if (!p.isAbsolute(override)) {
    throw StateError('The staging Agent home override must be absolute.');
  }
  return p.normalize(override);
}

/// Lets a personal staging build open an existing App data folder in place,
/// such as the production App's, instead of its own. Empty keeps the default.
String? stagingAppDataOverride({
  String override = const String.fromEnvironment('SKILLDECK_STAGING_APP_DATA'),
}) {
  if (override.isEmpty) return null;
  if (!p.isAbsolute(override)) {
    throw StateError('The staging App data override must be absolute.');
  }
  return p.normalize(override);
}
