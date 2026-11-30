import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_manager/features/settings/models/app_settings.dart';

/// Paths shared by the debug acceptance App and its offline fixture tool.
final class M8ScratchPaths {
  const M8ScratchPaths._(this.root);

  final String root;

  String get support => p.join(root, 'support');
  String get appData => p.join(support, 'agent_skills');
  String get workspace => p.join(appData, 'workspace');
  String get agents => p.join(root, 'agents');

  static Future<M8ScratchPaths> validate(
    String root, {
    String? bundleIdentifier,
  }) async {
    final device = p.basename(root);
    final expectedBundle = switch (device) {
      'device-a' => 'com.feiyuliu.skilldeck.m8a',
      'device-b' => 'com.feiyuliu.skilldeck.m8b',
      _ => null,
    };
    if (expectedBundle == null ||
        (bundleIdentifier != null && bundleIdentifier != expectedBundle) ||
        !p.isAbsolute(root) ||
        p.basename(p.dirname(root)) != 'SkillDeckM8' ||
        !await Directory(root).exists() ||
        await Directory(root).resolveSymbolicLinks() != root) {
      throw StateError(
        'Acceptance requires a matching bundle and scratch root.',
      );
    }
    final paths = M8ScratchPaths._(root);
    await paths.validateDirectory(paths.workspace);
    await paths.validateDirectory(p.join(paths.appData, 'translations'));
    await paths.validateDirectory(paths.agents);
    return paths;
  }

  /// A missing directory is safe to create under a validated existing parent.
  Future<void> validateDirectory(String path) async {
    if (path != p.normalize(path) || !p.isWithin(root, path)) {
      throw StateError('Acceptance directory must be inside the scratch root.');
    }
    var parent = root;
    for (final component in p.split(p.relative(path, from: root))) {
      parent = p.join(parent, component);
      switch (await FileSystemEntity.type(parent, followLinks: false)) {
        case FileSystemEntityType.notFound:
          return;
        case FileSystemEntityType.directory:
          continue;
        default:
          throw StateError('Acceptance directory must be a real directory.');
      }
    }
  }

  Future<void> validateAgentSettings(AppSettings settings) async {
    for (final agent in settings.customAgents) {
      final platform = agent.platforms[AppDesktopPlatform.macos];
      if (platform == null) continue;
      if (platform.projectSkillsPath != null ||
          platform.projectDiscoverySkillsPaths.isNotEmpty) {
        // Project-relative paths can resolve outside the isolated Agent home.
        throw StateError('Acceptance custom Agents must use global paths.');
      }
      for (final path in [
        ?platform.globalSkillsPath,
        ...platform.globalDiscoverySkillsPaths,
      ]) {
        if (!p.isWithin(agents, path)) {
          throw StateError(
            'Acceptance custom Agent paths must use the scratch home.',
          );
        }
        await validateDirectory(path);
      }
    }
  }
}
