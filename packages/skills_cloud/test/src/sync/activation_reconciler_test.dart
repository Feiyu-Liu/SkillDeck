import 'dart:convert';

import 'package:skills_cloud/skills_cloud.dart'
    show ActivationAttentionReason, SyncMetadataState;
import 'package:skills_cloud/testing.dart';
import 'package:test/test.dart';

import 'metadata_reconciler_test.dart' show cloudMetadata;
import 'reconciler_test.dart' show device, git;

void main() {
  late FakeCloudService service;
  setUp(() {
    service = FakeCloudService(supportsMetadata: true);
    addTearDown(service.client.close);
  });
  Iterable<String> writes() => service.requests
      .where((r) => r.method == 'PUT' && r.path.contains('/activations/'))
      .map((r) => r.path.split('/').last);

  test('shared location sends every available member only for local changes; peers seed gaps and never echo', () async {
    final source = FakeActivationWorkspace({
      'shared': {'codex': 'Codex', 'amp': 'Amp'},
      'solo': {'claude-code': 'Claude Code'},
    });
    final target = FakeActivationWorkspace({
      'shared': {'codex': 'Codex', 'amp': 'Amp'},
      'other': {'cursor': 'Cursor'},
    });
    final a = await device(service, 'A', existingWorkspace: source);
    final b = await device(service, 'B', existingWorkspace: target);
    final skill = source.seed(source: git());
    source.setGlobal(skill.id, 'shared', true);
    await a.sync.startSyncing(skill.id);
    expect(writes(), unorderedEquals(['amp', 'codex', 'claude-code']));
    final id = (await a.state.links()).single.lineageId!;
    service.requests.clear();
    expect((await b.sync.bootstrap()).activationOfferSkillIds, isEmpty);
    final peer = (await b.state.links()).single.managedSkillId;
    expect(target.activations[peer], {'shared'});
    await b.sync.checkLocalChanges();
    expect(writes(), ['cursor']);
    final seeded = (await cloudMetadata(b.sync, id)).activations!;
    expect(seeded['cursor']!.enabled, isFalse);
    expect(seeded['claude-code']!.version, 1);
    service.requests.clear();
    target.setGlobal(peer, 'shared', false);
    await b.sync.checkLocalChanges();
    expect(writes(), unorderedEquals(['amp', 'codex']));
    service.requests.clear();
    await a.sync.feedCheck();
    await a.sync.checkLocalChanges();
    expect(source.activations[skill.id], isEmpty);
    expect(writes(), isEmpty);
  });

  test('an Agent detected after bootstrap adopts its cloud choice without a Workspace change', () async {
    final source = FakeActivationWorkspace({
      'claude': {'claude-code': 'Claude Code'},
      'codex': {'codex': 'Codex'},
    });
    // The peer starts with no Agents installed.
    final target = FakeActivationWorkspace({});
    final a = await device(service, 'A', existingWorkspace: source);
    final b = await device(service, 'B', existingWorkspace: target);
    final skill = source.seed(source: git());
    source.setGlobal(skill.id, 'claude', true);
    await a.sync.startSyncing(skill.id);
    await b.sync.bootstrap();
    final peer = (await b.state.links()).single.managedSkillId;
    expect(target.activations[peer] ?? const <String>{}, isEmpty);
    await b.sync.checkLocalChanges();
    service.requests.clear();

    target.locations['claude'] = {'claude-code': 'Claude Code'};
    target.locations['codex'] = {'codex': 'Codex'};
    await b.sync.checkLocalChanges();
    expect(target.activations[peer], {'claude'});
    expect(writes(), isEmpty, reason: 'adopting must not echo to the cloud');

    // The next pass handles the apply's own Workspace commit without echoing;
    // after that the recorded Agents are not read again.
    await b.sync.checkLocalChanges();
    expect(writes(), isEmpty);
    service.requests.clear();
    await b.sync.checkLocalChanges();
    expect(service.requests, isEmpty);
  });

  test('a key joining a recorded folder publishes its local state; a lone key adopts the cloud', () async {
    final source = FakeActivationWorkspace({
      'shared': {'codex': 'Codex', 'amp': 'Amp'},
      'solo': {'claude-code': 'Claude Code'},
    });
    // The peer reaches the shared folder only through the Universal key.
    final target = FakeActivationWorkspace({
      'shared': {'universal': 'Universal'},
    });
    final a = await device(service, 'A', existingWorkspace: source);
    final skill = source.seed(source: git());
    source.setGlobal(skill.id, 'shared', true);
    await a.sync.startSyncing(skill.id);
    final id = (await a.state.links()).single.lineageId!;
    // A blank peer seeds the Universal key from its own empty folder.
    final b = await device(service, 'B', existingWorkspace: target);
    await b.sync.bootstrap();
    await b.sync.checkLocalChanges();
    final peer = (await b.state.links()).single.managedSkillId;
    var entries = (await cloudMetadata(a.sync, id)).activations!;
    expect(entries['universal']!.enabled, isFalse);
    service.requests.clear();

    // The Device that knows the folder's members claims the Universal key,
    // backfills a joining key without an entry, and leaves a new folder alone.
    source.locations['shared']!['universal'] = 'Universal';
    source.locations['solo']!['opencode'] = 'OpenCode';
    source.locations['new'] = {'cursor': 'Cursor'};
    await a.sync.checkLocalChanges();
    expect(writes(), unorderedEquals(['universal', 'opencode']));
    expect(source.activations[skill.id], {'shared'});
    entries = (await cloudMetadata(a.sync, id)).activations!;
    expect(entries['universal']!.enabled, isTrue);
    expect(entries['opencode']!.enabled, isFalse);
    expect(entries.keys, isNot(contains('cursor')));
    service.requests.clear();

    await b.sync.feedCheck();
    expect(target.activations[peer], {'shared'});
    await b.sync.checkLocalChanges();
    expect(writes(), isEmpty, reason: 'adopting must not echo to the cloud');

    target.setGlobal(peer, 'shared', false);
    await b.sync.checkLocalChanges();
    expect(writes(), ['universal']);
    service.requests.clear();
    await a.sync.feedCheck();
    expect(source.activations[skill.id], isEmpty);
    await a.sync.checkLocalChanges();
    expect(writes(), isEmpty);
  });

  test('a disabled switch pauses reads and writes; enabling adopts cloud and seeds the missing Agents', () async {
    final local = FakeActivationWorkspace({
      'first': {'codex': 'Codex'},
      'second': {'amp': 'Amp'},
    });
    final a = await device(service, 'A', existingWorkspace: local);
    a.sync.notesEnabled = false;
    await a.sync.setActivations(false);
    final skill = local.seed(source: git());
    await a.sync.startSyncing(skill.id);
    final lineage = (await a.state.links()).single.lineageId!;
    await a.sync.api.writeActivation(
      lineage,
      'codex',
      enabled: true,
      version: 0,
    );
    service.requests.clear();
    local.setGlobal(skill.id, 'second', true);
    await a.sync.checkLocalChanges();
    await a.sync.feedCheck();
    expect(local.activations[skill.id], {'second'});
    expect(writes(), isEmpty);
    await a.sync.setActivations(true);
    await a.sync.checkLocalChanges();
    expect(local.activations[skill.id], {'first', 'second'});
    expect(writes(), ['amp']);
    final noEntries = await device(
      service,
      'B',
      existingWorkspace: FakeActivationWorkspace({}),
    );
    final another = local.seed(name: 'other', source: git('other'));
    await a.sync.setActivations(false);
    await a.sync.startSyncing(another.id);
    expect(
      (await noEntries.sync.bootstrap()).activationOfferSkillIds,
      hasLength(1),
    );
  });

  test('applying a single remote entry does not publish shared siblings, including after restart', () async {
    final local = FakeActivationWorkspace({
      'shared': {'codex': 'Codex', 'amp': 'Amp'},
    });
    final a = await device(service, 'A', existingWorkspace: local);
    final skill = local.seed(source: git());
    await a.sync.startSyncing(skill.id);
    final id = (await a.state.links()).single.lineageId!;
    await a.sync.api.writeActivation(id, 'codex', enabled: true, version: 1);
    service.requests.clear();
    await a.sync.feedCheck();
    expect(local.activations[skill.id], {'shared'});
    final restarted = await device(
      service,
      'A',
      existingWorkspace: local,
      existingState: a.state,
    );
    await restarted.sync.feedCheck();
    await restarted.sync.checkLocalChanges();
    expect(writes(), isEmpty);
    final entries = (await cloudMetadata(a.sync, id)).activations!;
    expect(entries['amp']!.enabled, isFalse);
    expect(entries['amp']!.version, 1);
  });

  test(
    'version race adopts returned state even with a workspace commit waiting',
    () async {
      final local = FakeActivationWorkspace({
        'shared': {'codex': 'Codex'},
      });
      final a = await device(service, 'A', existingWorkspace: local);
      final skill = local.seed(source: git());
      await a.sync.startSyncing(skill.id);
      final id = (await a.state.links()).single.lineageId!;
      local.setGlobal(skill.id, 'shared', true);
      service.beforeRequest = (request) async {
        if (!request.url.path.endsWith('/activations/codex') ||
            request.method != 'PUT') {
          return;
        }
        service.beforeRequest = null;
        await a.sync.api.writeActivation(
          id,
          'codex',
          enabled: true,
          version: 1,
        );
        await a.sync.api.writeActivation(
          id,
          'codex',
          enabled: false,
          version: 2,
        );
      };
      await a.sync.checkLocalChanges();
      expect(local.activations[skill.id], isEmpty);
      expect(
        (await cloudMetadata(a.sync, id)).activations!['codex']!.version,
        3,
      );
      service.requests.clear();
      await a.sync.checkLocalChanges();
      expect(writes(), isEmpty);
    },
  );

  test('persistent apply failure advances the feed after three passes and recovers', () async {
    final source = FakeActivationWorkspace({
      'solo': {'codex': 'Codex'},
    });
    final target = FakeActivationWorkspace({
      'solo': {'codex': 'Codex'},
    });
    final a = await device(service, 'A', existingWorkspace: source);
    final b = await device(service, 'B', existingWorkspace: target);
    final skill = source.seed(source: git());
    await a.sync.startSyncing(skill.id);
    final lineage = (await a.state.links()).single.lineageId!;
    expect((await b.sync.bootstrap()).completed, isTrue);
    final peer = (await b.state.links()).single.managedSkillId;
    final cursor = await b.state.feedCursor();
    await a.sync.api.writeActivation(
      lineage,
      'codex',
      enabled: true,
      version: 1,
    );
    target.retry.add('solo');
    expect((await b.sync.feedCheck()).succeeded, isFalse);
    expect(await b.state.feedCursor(), cursor);
    final saved = jsonDecode(
      jsonEncode((await b.state.metadataState()).toJson()),
    ) as Map<String, dynamic>;
    await b.state.setMetadataState(SyncMetadataState.fromJson(saved));
    final restarted = await device(
      service,
      'B',
      existingWorkspace: target,
      existingState: b.state,
    );
    expect((await restarted.sync.feedCheck()).succeeded, isFalse);
    expect((await restarted.sync.feedCheck()).succeeded, isTrue);
    expect(await b.state.feedCursor(), isNot(cursor));
    expect(
      restarted.sync.activationAttention[peer],
      ActivationAttentionReason.applyFailed,
    );
    expect(target.activations[peer] ?? const <String>{}, isEmpty);

    target.retry.clear();
    expect((await restarted.sync.checkLocalChanges()).succeeded, isTrue);
    expect(target.activations[peer], {'solo'});
    expect(restarted.sync.activationAttention, isEmpty);
    expect((await b.state.metadataState()).activationApplyFailures, isEmpty);

    // A newer cloud version clears the attention from the earlier failure.
    target.retry.add('solo');
    await a.sync.api.writeActivation(
      lineage,
      'codex',
      enabled: false,
      version: 2,
    );
    expect((await restarted.sync.feedCheck()).succeeded, isFalse);
    expect((await restarted.sync.feedCheck()).succeeded, isFalse);
    expect((await restarted.sync.feedCheck()).succeeded, isTrue);
    expect(
      restarted.sync.activationAttention[peer],
      ActivationAttentionReason.applyFailed,
    );
    await a.sync.api.writeActivation(
      lineage,
      'codex',
      enabled: true,
      version: 3,
    );
    expect((await restarted.sync.feedCheck()).succeeded, isTrue);
    expect(target.activations[peer], {'solo'});
    expect(restarted.sync.activationAttention, isEmpty);
    expect((await b.state.metadataState()).activationApplyFailures, isEmpty);
  });
}
