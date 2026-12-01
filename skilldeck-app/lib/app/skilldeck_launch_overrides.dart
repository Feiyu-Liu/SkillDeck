import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';

final class SkillDeckLaunchOverrides {
  const SkillDeckLaunchOverrides({
    this.supportDirectory,
    this.appDataPath,
    this.workspacePath,
    this.agentHomePath,
    this.validateAgentSettings,
    this.secureStorage,
    this.analyticsEnabled = true,
    this.commandHostEnvironment,
    this.providers = const [],
  });

  final String? supportDirectory;
  final String? appDataPath;
  final String? workspacePath;
  final String? agentHomePath;
  final Future<void> Function(AppSettings)? validateAgentSettings;
  final FlutterSecureStorage? secureStorage;
  final bool analyticsEnabled;
  final Map<String, String>? commandHostEnvironment;
  final List<Override> providers;
}
