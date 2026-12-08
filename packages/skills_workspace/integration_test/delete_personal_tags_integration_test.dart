import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../test/support/drift_facade_fixture.dart';

void main() {
  test('deletes 125 assigned tags in one real Workspace operation', () async {
    final fixture = await DriftFacadeFixture.create(activate: false);
    await driftSuccess(fixture.repository.close());

    final tagIds = List.generate(
      125,
      (i) => '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
    );
    // Seed the workload without timing 125 unrelated tag creation operations.
    final database = sqlite3.open(
      path.join(fixture.workspacePath, 'workspace.sqlite'),
    );
    try {
      database.execute('PRAGMA foreign_keys = ON');
      database.execute('BEGIN');
      for (final (i, id) in tagIds.indexed) {
        database.execute(
          'INSERT INTO personal_tags (id, normalized_key, display_name, '
          'created_at_micros, updated_at_micros) VALUES (?, ?, ?, 1, 1)',
          [id, 'TAG $i', 'Tag $i'],
        );
        database.execute(
          'INSERT INTO skill_tag_assignments (managed_skill_id, personal_tag_id, '
          'created_at_micros) VALUES (?, ?, 1)',
          [fixture.managedSkillId.value, id],
        );
      }
      database.execute('COMMIT');
    } finally {
      database.close();
    }

    final repository = fixture.createRepository();
    final before = await driftSuccess(repository.open());
    expect(before.personalTags, hasLength(tagIds.length));
    final historyBefore = await driftSuccess(
      repository.inspectOperationHistory(const OperationHistoryRequest()),
    );
    final deletion = repository.deletePersonalTags(
      DeletePersonalTagsRequest(tagIds: tagIds),
    );
    final after = await driftSuccess(deletion);

    expect(after.revision, before.revision.next());
    expect(after.personalTags, isEmpty);
    expect(after.findSkill(fixture.managedSkillId)!.personalTagIds, isEmpty);
    final historyAfter = await driftSuccess(
      repository.inspectOperationHistory(const OperationHistoryRequest()),
    );
    expect(historyAfter.entries, hasLength(historyBefore.entries.length + 1));
    final record = historyAfter.entries
        .where(
          (entry) => entry.kind == WorkspaceOperationKind.deletePersonalTags,
        )
        .single;
    expect(record.operationId, deletion.operationId);
  });
}
