// Test-fixture preparation only. The owning acceptance App must be closed.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_manager/acceptance/m8_scratch_paths.dart';
import 'package:skills_workspace/skills_workspace.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3 ||
      ![
        '/Users/Shared/SkillDeckM8/device-a',
        '/Users/Shared/SkillDeckM8/device-b',
      ].contains(args[0])) {
    throw ArgumentError(
      'Expected a named M8 scratch Device, action and Slot Key.',
    );
  }
  final paths = await M8ScratchPaths.validate(args[0]);
  final repository = createSkillsRepository(
    SkillsRepositoryConfiguration(
      rootPath: paths.workspace,
      agentHomePath: paths.agents,
    ),
  );
  T value<T>(SkillsResult<T> result) => result.fold(
    onSuccess: (success) => success.value,
    onFailure: (failure) => throw StateError(failure.code.name),
    onCommittedFinalizationPending: (_) =>
        throw StateError('finalizationPending'),
  );
  try {
    value(await repository.open().completed);
    final skill = repository.snapshot.managedSkills.singleWhere(
      (s) => s.slotKey == args[2],
    );
    switch (args[1]) {
      case 'draft':
      case 'commit':
        if (args.length != 5 ||
            !['body.md', 'other.md', 'SKILL.md'].contains(args[3])) {
          throw ArgumentError('Expected a fixture filename and its text.');
        }
        final draft = value(
          await repository
              .ensureDraft(EnsureDraftRequest(managedSkillId: skill.id))
              .completed,
        );
        await File(p.join(draft.path, args[3])).writeAsString(args[4]);
        if (args[1] == 'commit') {
          value(
            await repository
                .publishDraft(PublishDraftRequest(managedSkillId: skill.id))
                .completed,
          );
        }
      case 'publish':
        value(
          await repository
              .publishDraft(PublishDraftRequest(managedSkillId: skill.id))
              .completed,
        );
      case 'track-main':
        final source = skill.source;
        if (source is! GitSourceDescriptor ||
            source.locator != 'https://github.com/anthropics/skills.git') {
          throw StateError('Expected the public Git fixture');
        }
        final fixturePacks = p.join(paths.root, 'fixture-packs');
        await paths.validateDirectory(fixturePacks);
        final temporary = await Directory(fixturePacks).create();
        final directory = await temporary.createTemp('retarget-');
        final pack = value(
          await repository
              .exportRevisionPack(
                ExportRevisionPackRequest(
                  managedSkillId: skill.id,
                  destinationPath: p.join(directory.path, 'history.pack'),
                ),
              )
              .completed,
        );
        final applied = value(
          await repository
              .applyRemoteState(
                RemoteSkillSourceReplacement(
                  managedSkillId: skill.id,
                  expectedEffective: pack.effective,
                  packPath: p.join(directory.path, 'history.pack'),
                  effective: pack.effective,
                  upstream: pack.upstream,
                  source: GitSourceDescriptor(
                    locator: source.locator,
                    ref: 'main',
                    repositorySubpath: source.repositorySubpath,
                    skillPath: source.skillPath,
                  ),
                ),
              )
              .completed,
        );
        if (applied is! RemoteApplySourceReplaced) {
          throw StateError('Source fixture preparation failed');
        }
      case 'history':
        final history = value(
          await repository
              .inspectPublishedHistory(
                PublishedHistoryRequest(managedSkillId: skill.id),
              )
              .completed,
        );
        stdout.writeln(
          jsonEncode({
            'history': history.revisions
                .map((r) => {'kind': r.kind.name, 'contentHash': r.contentHash})
                .toList(),
          }),
        );
      default:
        throw ArgumentError('Unknown fixture action');
    }
    stdout.writeln(
      jsonEncode({'action': args[1], 'slotKey': args[2], 'ok': true}),
    );
  } finally {
    value(await repository.close().completed);
  }
}
