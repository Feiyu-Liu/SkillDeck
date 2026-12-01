import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/acceptance/m8_scratch_paths.dart';
import 'package:skills_manager/app/skilldeck_launch_overrides.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/data/secure_cloud_session_store.dart';

import 'main.dart' as app;

Future<void> main(List<String> args) async {
  if (!kDebugMode || !Platform.isMacOS) {
    throw StateError('Acceptance requires an isolated macOS debug bundle.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  const root = String.fromEnvironment('SKILLDECK_ACCEPTANCE_ROOT');
  final paths = await M8ScratchPaths.validate(
    root,
    bundleIdentifier: (await PackageInfo.fromPlatform()).packageName,
  );
  final device = p.basename(root);
  final storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      usesDataProtectionKeychain: false,
      accountName: 'skilldeck.m8.$device',
    ),
  );
  return app.runSkillDeck(
    args,
    overrides: SkillDeckLaunchOverrides(
      supportDirectory: paths.support,
      appDataPath: paths.appData,
      workspacePath: paths.workspace,
      agentHomePath: paths.agents,
      validateAgentSettings: paths.validateAgentSettings,
      secureStorage: storage,
      analyticsEnabled: false,
      commandHostEnvironment: {'HOME': paths.agents},
      providers: [
        cloudSessionStoreProvider.overrideWithValue(
          SecureCloudSessionStore(storage: storage),
        ),
        cloudOriginDefineProvider.overrideWithValue('http://127.0.0.1:8787'),
        cloudDeviceProvider.overrideWithValue(
          () async => CloudDevice(
            name: device == 'device-a' ? 'M8 Device A' : 'M8 Device B',
            platform: CloudDevicePlatform.macos,
          ),
        ),
      ],
    ),
  );
}
