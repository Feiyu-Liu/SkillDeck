import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/data/cloud_device_identity.dart';
import 'package:skills_manager/features/cloud/data/file_sync_state_store.dart';

void main() {
  late Directory support;
  late List<FileSyncStateDiagnostic> diagnostics;
  const account = 'opaque-account-value';
  const device = 'opaque-device-value';
  late CloudServiceOrigin origin;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('file-sync-state-');
    addTearDown(() => support.delete(recursive: true));
    diagnostics = [];
    origin = CloudServiceOrigin.parse('https://cloud.example.com');
  });

  FileSyncStateStore store({
    String accountId = account,
    String deviceId = device,
    CloudServiceOrigin? serviceOrigin,
  }) => FileSyncStateStore(
    supportDirectory: support.path,
    origin: serviceOrigin ?? origin,
    accountId: accountId,
    deviceId: deviceId,
    onDiagnostic: diagnostics.add,
  );

  test('the default Windows staging scope marker fits within MAX_PATH', () {
    const support =
        r'C:\Users\abcdefghijklmnopqrst\AppData\Roaming\Feiyu Liu\SkillDeck Staging';
    expect(
      p.windows
          .join(support, 'cloud', 'scope', 'a' * 64, 'b' * 64, 'c' * 64)
          .length,
      280,
    );
    final marker = p.windows.join(
      syncScopeDirectory(
        support,
        origin: origin,
        deviceId: device,
        paths: p.windows,
      ),
      syncScopeKey(['local'], paths: p.windows),
      syncScopeKey([account], paths: p.windows),
    );
    expect(marker.length, 232);
    expect(marker.length, lessThanOrEqualTo(259));
    expect(syncScopeKey([account], paths: p.posix), hasLength(64));
  });

  test('account scope survives unlink and purging B preserves A', () async {
    final a = store(), b = store(accountId: 'other');
    const local = SyncLink(managedSkillId: 'local', lineageId: 'lineage');
    expect(await b.eligible('local'), isTrue);
    await a.put(local);
    await a.unlink('local');
    expect(await b.eligible('local'), isFalse);
    await b.put(local);
    expect(await b.eligible('local'), isTrue);
    await b.setFeedCursor('cursor');
    await b.clearAccount();
    expect(await b.links(), isEmpty);
    expect(await b.feedCursor(), isNull);
    expect(await b.eligible('local'), isFalse);
    await a.clearAccount();
    expect(await b.eligible('local'), isTrue);
  });

  test(
    'derives stable opaque source IDs across opens and separates installations',
    () async {
      final identities = await Future.wait([
        CloudDeviceIdentity.load(support.path),
        CloudDeviceIdentity.load(support.path),
      ]);
      final reopened = await CloudDeviceIdentity.load(support.path);
      final other = await Directory.systemTemp.createTemp(
        'other-cloud-device-',
      );
      addTearDown(() => other.delete(recursive: true));
      final isolated = await CloudDeviceIdentity.load(other.path);
      final source = ['local', '/private/project/skills'];
      final id = identities.first.sourceIdFor(source);
      expect(id, matches('^[0-9a-f]{64}\$'));
      expect(identities.last.sourceIdFor(source), id);
      expect(reopened.sourceIdFor(source), id);
      expect(isolated.sourceIdFor(source), isNot(id));
      expect(
        reopened.sourceIdFor(['local', '/other/project/skills']),
        isNot(id),
      );
      final tagKey = identities.first.tagCreationKey('tag-one');
      expect(tagKey, matches('^[0-9a-f]{64}\$'));
      expect(reopened.tagCreationKey('tag-one'), tagKey);
      expect(isolated.tagCreationKey('tag-one'), isNot(tagKey));
      expect(reopened.tagCreationKey('tag-two'), isNot(tagKey));
      expect(reopened.sourceIdFor(['tag-one']), isNot(tagKey));
    },
  );

  test('persists complete state atomically and isolates origin, account and Device', () async {
    final writer = store();
    const link = SyncLink(
      managedSkillId: 'managed',
      lineageId: 'lineage',
      clientKey: 'pending-key',
      version: 8,
      generation: 3,
      effective: 'last-synced-effective',
      sourceEpoch: 'local-source-epoch',
      uploadBlockedByQuota: true,
      attentionAttempt: (
        version: 9,
        effective: 'blocked-effective',
        outcome: SyncNeedsAttention(
          AttentionReason.slotOccupied,
          deviceName: 'Studio Mac',
          occupant: 'other-local-skill',
        ),
      ),
    );
    await Future.wait([
      writer.put(link),
      writer.setFeedCursor('server-position'),
      writer.setWorkspaceCursor('41'),
      writer.setExcluded('excluded-lineage', true),
    ]);
    final reader = store();
    final restored = (await reader.links()).single;
    expect(restored.managedSkillId, link.managedSkillId);
    expect(restored.lineageId, link.lineageId);
    expect(restored.clientKey, link.clientKey);
    expect(restored.version, link.version);
    expect(restored.generation, link.generation);
    expect(restored.effective, link.effective);
    expect(restored.sourceEpoch, link.sourceEpoch);
    expect(restored.uploadBlockedByQuota, isTrue);
    expect(restored.attentionAttempt!.version, 9);
    expect(restored.attentionAttempt!.effective, 'blocked-effective');
    expect(
      restored.attentionAttempt!.outcome.reason,
      AttentionReason.slotOccupied,
    );
    expect(restored.attentionAttempt!.outcome.deviceName, 'Studio Mac');
    expect(restored.attentionAttempt!.outcome.occupant, 'other-local-skill');
    expect(await reader.feedCursor(), 'server-position');
    expect(await reader.workspaceCursor(), '41');
    expect(await reader.exclusions(), {'excluded-lineage'});
    expect(await store(accountId: 'other-account').links(), isEmpty);
    expect(await store(deviceId: 'other-device').links(), isEmpty);
    expect(
      await store(
        serviceOrigin: CloudServiceOrigin.parse('https://other.example.com'),
      ).links(),
      isEmpty,
    );
    expect(diagnostics, isEmpty);
    final file = support
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .single;
    final stored = await file.readAsString();
    for (final value in [
      account,
      device,
      origin.toString(),
      'token',
      'email',
    ]) {
      expect(file.path, isNot(contains(value)));
      expect(stored, isNot(contains(value)));
    }

    await reader.unlink('managed');
    await reader.setFeedCursor(null);
    await reader.setExcluded('excluded-lineage', false);
    expect(await store().links(), isEmpty);
    expect(await store().feedCursor(), isNull);
    expect(await store().exclusions(), isEmpty);
    expect(
      support
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.json')),
      hasLength(1),
    );
  });

  test('upgrades a pre-metadata file and persists the metadata only in its account', () async {
    final old = store();
    await old.put(
      const SyncLink(managedSkillId: 'skill', lineageId: 'lineage'),
    );
    await old.setFeedCursor('content-cursor');
    final file = support
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .single;
    final legacy =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    legacy.remove('metadata');
    await file.writeAsString(jsonEncode(legacy));

    final upgraded = store();
    expect((await upgraded.metadataState()).bootstrapped, isFalse);
    expect((await upgraded.links()).single.lineageId, 'lineage');
    expect(await upgraded.feedCursor(), 'content-cursor');
    const metadata = SyncMetadataState(
      bootstrapped: true,
      knownTagIds: {'known-local-tag'},
      eligibleTagIds: {'new-local-tag'},
    );
    await upgraded.setMetadataState(metadata);
    expect((await store().metadataState()).toJson(), metadata.toJson());
    expect((await store().links()).single.lineageId, 'lineage');
    expect(
      (await store(accountId: 'other-account').metadataState()).knownTagIds,
      isNull,
    );
    expect(
      (await store(deviceId: 'other-device').metadataState()).lineages,
      isEmpty,
    );
    expect(diagnostics, isEmpty);
  });

  test(
    'quarantines a truncated file and reopens with no upload candidates',
    () async {
      await store().put(
        const SyncLink(managedSkillId: 'managed', clientKey: 'pending'),
      );
      final original = support
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .single;
      await original.writeAsString('{"version":1,"links":[');
      final recovered = store();
      expect(await recovered.links(), isEmpty);
      expect(await recovered.feedCursor(), isNull);
      expect(await recovered.workspaceCursor(), isNull);
      expect(await recovered.exclusions(), isEmpty);
      expect(diagnostics, [FileSyncStateDiagnostic.corrupt]);
      expect(await original.exists(), isFalse);
      final moved = support
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.invalid'))
          .single;
      expect(moved.path, endsWith('.invalid'));
      expect(await moved.readAsString(), '{"version":1,"links":[');
      await recovered.setFeedCursor('fresh-from-bootstrap');
      expect(await store().feedCursor(), 'fresh-from-bootstrap');
    },
  );
}
