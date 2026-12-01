import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';
import 'package:skills_workspace/src/infrastructure/workspace_layout.dart';

final class _CrashAfterStaging extends IOOverrides {
  @override
  File createFile(String filePath) {
    final parts = path.split(filePath);
    if (parts.any(
          (part) =>
              part.startsWith(WorkspaceLayout.revisionPackTemporaryPrefix),
        ) &&
        path.basename(filePath).startsWith('pack-') &&
        path.extension(filePath) == '.pack') {
      // The main isolate first opens this file after the worker verifies the
      // staged pack, before the normal Install transaction starts.
      exit(71);
    }
    return super.createFile(filePath);
  }
}

Future<void> main(List<String> args) async {
  final [workspace, pack, revision, _] = args;
  final repository = createSkillsRepository(
    SkillsRepositoryConfiguration(
      rootPath: workspace,
      agentHomePath: path.join(path.dirname(workspace), 'home'),
    ),
  );
  final opened = await repository.open().completed;
  if (opened is! SkillsSuccess<RepositorySnapshot>) exit(2);
  await IOOverrides.runWithIOOverrides(
    () => repository
        .install(
          InstallRequest(
            source: CloudReleaseSourceDescriptor(
              origin: 'https://example.invalid',
              channelId: 'ch_example',
              releaseId: 'rel_1',
              slug: 'example-skill',
              displayLabel: 'Example',
            ),
            releasePack: ReleasePack(
              packPath: pack,
              revision: RevisionId(revision),
            ),
            activationSelection: const ActivationSelection.none(),
          ),
        )
        .completed,
    _CrashAfterStaging(),
  );
  exit(3);
}
