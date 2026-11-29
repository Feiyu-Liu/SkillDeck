import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_manager/acceptance/m8_scratch_paths.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';

void main() {
  late Directory temporary;
  late String root;
  const bundleA = 'com.feiyuliu.skilldeck.m8a';
  const bundleB = 'com.feiyuliu.skilldeck.m8b';

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('m8-scratch-paths-');
    root = p.join(
      await temporary.resolveSymbolicLinks(),
      'SkillDeckM8',
      'device-a',
    );
    await Directory(root).create(recursive: true);
  });

  tearDown(() => temporary.delete(recursive: true));

  test('pairs the scratch device with its exact bundle identifier', () async {
    expect(
      (await M8ScratchPaths.validate(root, bundleIdentifier: bundleA)).root,
      root,
    );
    for (final wrongBundle in [bundleB, '$bundleA.other']) {
      await expectLater(
        M8ScratchPaths.validate(root, bundleIdentifier: wrongBundle),
        throwsStateError,
      );
    }
  });

  test(
    'rejects linked scratch descendants including intermediate paths',
    () async {
      final outside = await Directory(p.join(temporary.path, 'outside'))
          .create();
      for (final relative in [
        'agents',
        'support',
        p.join('support', 'agent_skills'),
        p.join('support', 'agent_skills', 'workspace'),
        p.join('support', 'agent_skills', 'translations'),
      ]) {
        final link = Link(p.join(root, relative));
        await link.parent.create(recursive: true);
        await link.create(outside.path);
        await expectLater(M8ScratchPaths.validate(root), throwsStateError);
        await link.delete();
      }
    },
  );

  test('confines custom macOS Agent paths to the scratch Agent home', () async {
    final paths = await M8ScratchPaths.validate(root);
    final inside = p.join(paths.agents, 'custom', 'skills');
    final outside = await Directory(p.join(temporary.path, 'outside')).create();
    final linked = Link(p.join(paths.agents, 'linked'));
    await linked.parent.create();
    await linked.create(outside.path);
    await paths.validateAgentSettings(_agentSettings(inside));
    for (final invalid in [
      _agentSettings(outside.path),
      _agentSettings(inside, discovery: [outside.path]),
      _agentSettings(inside, discovery: [linked.path]),
      _agentSettings(inside, project: '.custom/skills'),
    ]) {
      await expectLater(paths.validateAgentSettings(invalid), throwsStateError);
    }
  });
}

AppSettings _agentSettings(
  String path, {
  List<String> discovery = const [],
  String? project,
}) => AppSettings(
  customAgents: [
    CustomAgentSettings(
      id: 'custom-test',
      displayName: 'Test',
      iconName: 'bot',
      platforms: {
        AppDesktopPlatform.macos: CustomAgentPlatformSettings(
          globalSkillsPath: path,
          globalDiscoverySkillsPaths: discovery,
          projectSkillsPath: project,
        ),
      },
    ),
  ],
);
