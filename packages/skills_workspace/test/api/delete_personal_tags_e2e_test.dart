import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/drift_facade_fixture.dart';

void main() {
  test(
    'batch request rejects empty or blank IDs and preserves unique order',
    () {
      for (final ids in <List<String>>[
        [],
        ['alpha', ' \t'],
      ]) {
        expect(
          () => DeletePersonalTagsRequest(tagIds: ids),
          throwsArgumentError,
        );
      }
      final input = ['beta', 'alpha', 'beta'];
      final request = DeletePersonalTagsRequest(tagIds: input);
      input.clear();
      expect(request.tagIds, ['beta', 'alpha']);
    },
  );

  late DriftFacadeFixture fixture;
  late SkillsRepository repository;
  late String alpha;
  late String beta;

  setUp(() async {
    fixture = await DriftFacadeFixture.create(activate: false);
    repository = fixture.repository;
    final tags = [
      for (final name in ['Alpha', 'Beta'])
        await driftSuccess(
          repository.createPersonalTag(CreatePersonalTagRequest(name: name)),
        ),
    ];
    alpha = tags[0].id;
    beta = tags[1].id;
    for (final tag in tags) {
      await driftSuccess(
        repository.assignPersonalTag(
          AssignPersonalTagRequest(
            managedSkillId: fixture.managedSkillId,
            tagId: tag.id,
          ),
        ),
      );
    }
  });

  Future<OperationHistoryPage> history() => driftSuccess(
    repository.inspectOperationHistory(const OperationHistoryRequest()),
  );

  Future<CommittedChangesAvailable> changesSince(
    RepositoryRevision since,
  ) async =>
      await driftSuccess(
            repository.inspectCommittedChanges(
              InspectCommittedChangesRequest(since: since),
            ),
          )
          as CommittedChangesAvailable;

  test(
    'one batch removes all tag assignments and records every affected Skill',
    () async {
      final source = await Directory(
        path.join(fixture.temporaryRoot.path, 'other-source'),
      ).create();
      await fixture.writeSkillMarkdown(source.path, name: 'other-skill');
      final installed =
          await driftSuccess(
                repository.install(
                  InstallRequest(
                    source: LocalSourceDescriptor(locator: source.path),
                  ),
                ),
              )
              as InstallCompleted;
      final other = installed.report.affectedSkillIds.single;
      final keep = await driftSuccess(
        repository.createPersonalTag(CreatePersonalTagRequest(name: 'Keep')),
      );
      for (final tagId in [beta, keep.id]) {
        await driftSuccess(
          repository.assignPersonalTag(
            AssignPersonalTagRequest(managedSkillId: other, tagId: tagId),
          ),
        );
      }

      final before = repository.snapshot.revision;
      final historyBefore = (await history()).entries
          .map((e) => e.operationId)
          .toSet();
      final operation = repository.deletePersonalTags(
        DeletePersonalTagsRequest(tagIds: [alpha, beta, alpha]),
      );
      final snapshot = await driftSuccess(operation);

      expect(snapshot.revision, before.next());
      expect(snapshot.personalTags.map((tag) => tag.id), [keep.id]);
      expect(
        snapshot.findSkill(fixture.managedSkillId)!.personalTagIds,
        isEmpty,
      );
      expect(snapshot.findSkill(other)!.personalTagIds, [keep.id]);
      final batch = (await history()).entries
          .where((entry) => !historyBefore.contains(entry.operationId))
          .single;
      expect(batch.operationId, operation.operationId);
      expect(batch.kind, WorkspaceOperationKind.deletePersonalTags);
      expect(batch.status, OperationTerminalStatus.succeeded);
      final affected = {fixture.managedSkillId, other};
      expect(
        batch.subjects.map((subject) => subject.managedSkillId),
        unorderedEquals(affected),
      );

      final feed = await changesSince(before);
      expect(feed.vocabularyChanged, isTrue);
      expect(feed.current, before.next());
      expect(
        feed.entries.map((entry) => entry.managedSkillId),
        unorderedEquals(affected),
      );
      for (final entry in feed.entries) {
        expect(entry.revision, before.next());
        expect(entry.kinds, {CommittedChangeKind.metadata});
      }
    },
  );

  test(
    'missing and previously deleted IDs fail the whole batch with details',
    () async {
      await driftSuccess(
        repository.deletePersonalTag(DeletePersonalTagRequest(tagId: beta)),
      );
      final before = repository.snapshot;
      final historyBefore = (await history()).entries
          .map((e) => e.operationId)
          .toList();
      final result = await repository
          .deletePersonalTags(
            DeletePersonalTagsRequest(
              tagIds: [alpha, 'unknown', beta, 'unknown'],
            ),
          )
          .completed;

      expect(result.failureOrNull?.code, SkillsErrorCode.personalTagNotFound);
      expect(result.failureOrNull?.context['missingTagIds'], ['unknown', beta]);
      expect(repository.snapshot, before);
      expect(
        (await history()).entries.map((e) => e.operationId),
        historyBefore,
      );
    },
  );

  test(
    'a late SQLite write failure rolls back every deletion and feed stamp',
    () async {
      final before = repository.snapshot;
      final database = sqlite3.open(
        path.join(fixture.workspacePath, 'workspace.sqlite'),
      );
      try {
        // Fail on the second deletion, after the first one and its cascades ran.
        database.execute("""
        CREATE TRIGGER fail_second_delete
        BEFORE DELETE ON personal_tags
        WHEN OLD.display_name = 'Beta'
        BEGIN SELECT RAISE(ABORT, 'fixture'); END
      """);
        await driftFailure(
          repository.deletePersonalTags(
            DeletePersonalTagsRequest(tagIds: [alpha, beta]),
          ),
          SkillsErrorCode.operationFailed,
          reason: 'businessCommitFailed',
        );
        final feed = await changesSince(before.revision);
        expect(feed.current, before.revision);
        expect(feed.vocabularyChanged, isFalse);
        expect(feed.entries, isEmpty);
      } finally {
        database.close();
      }

      await driftSuccess(repository.close());
      repository = fixture.createRepository();
      final reopened = await driftSuccess(repository.open());
      expect(reopened.revision, before.revision);
      expect(
        reopened.personalTags.map((tag) => tag.id),
        unorderedEquals([alpha, beta]),
      );
      expect(
        reopened.findSkill(fixture.managedSkillId)!.personalTagIds,
        unorderedEquals([alpha, beta]),
      );
    },
  );
}
