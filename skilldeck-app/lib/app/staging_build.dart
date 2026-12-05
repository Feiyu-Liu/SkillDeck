import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

const isStagingBuild = String.fromEnvironment('SKILLDECK_ENV') == 'staging';
const stagingBundleIdentifier = 'com.feiyuliu.skilldeck.staging';
const stagingCloudOrigin = 'https://cloud-staging.skilldeck.cc';
const stagingWebsiteOrigin = 'https://staging.skilldeck.cc';
const skillDeckWebsiteOrigin = isStagingBuild
    ? stagingWebsiteOrigin
    : 'https://skilldeck.cc';
const stagingSecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(
    accountName: 'skilldeck.staging',
    usesDataProtectionKeychain: false,
  ),
);

String? stagingHome({
  required bool staging,
  required String? bundleIdentifier,
  required String? userHome,
}) {
  if (staging != (bundleIdentifier == stagingBundleIdentifier)) {
    throw StateError('The staging build and macOS bundle must match.');
  }
  if (!staging) return null;
  if (userHome == null || !p.isAbsolute(userHome)) {
    throw StateError('Staging requires an absolute user home.');
  }
  return p.join(userHome, '.skilldeck-staging');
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
