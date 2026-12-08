import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';

Future<void> main(List<String> args) async {
  final [workspace, agentHome, ...tagIds] = args;
  final repository = createSkillsRepository(
    SkillsRepositoryConfiguration(
      rootPath: workspace,
      agentHomePath: agentHome,
    ),
  );
  if (!(await repository.open().completed).isSuccess) exit(1);

  final active = path.join(workspace, 'control-plane-backups', '0');
  await Directory(active).rename('$active.parked');
  await File(active).writeAsString('Block backup publication', flush: true);

  final result = await repository
      .deletePersonalTags(DeletePersonalTagsRequest(tagIds: tagIds))
      .completed;
  // Exit without closing so startup must recover the committed journal.
  exit(result.isCommittedFinalizationPending ? 42 : 2);
}
