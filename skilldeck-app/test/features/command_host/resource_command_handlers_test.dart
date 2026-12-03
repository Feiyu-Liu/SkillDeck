import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_cli.dart';
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_manager/features/command_host/data/command_approval.dart';
import 'package:skills_manager/features/command_host/data/command_approval_registry.dart';
import 'package:skills_manager/features/command_host/data/command_host_dispatcher.dart';
import 'package:skills_manager/features/command_host/data/command_host_server.dart';
import 'package:skills_manager/features/command_host/data/resource_command_handlers.dart';
import 'package:skills_manager/features/resources/data/resource_repository.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_resources/skills_resources.dart';

import 'support/approval_presenter.dart';

void main() {
  late Directory root;
  late ResourceRepository repo;
  late ResourceExportCache cache;
  late CommandHostDispatcher host;
  late CommandApprovalRegistry approvals;
  late ApprovalPresenter presenter;
  var available = true;
  setUp(() async {
    root = Directory(
      await (await Directory.systemTemp.createTemp('t78-'))
          .resolveSymbolicLinks(),
    );
    addTearDown(() => root.delete(recursive: true));
    repo = (await ResourceRepository.open(
      root,
    ) as ResourceSuccess<ResourceRepository>).value;
    addTearDown(repo.close);
    available = true;
    Future<ResourceRepository?> repository() async => available ? repo : null;
    presenter = ApprovalPresenter();
    approvals = CommandApprovalRegistry(
      presenter: presenter,
      repository: () => throw StateError('Unexpected Workspace access'),
      resourceRepository: repository,
    );
    addTearDown(approvals.close);
    cache = ResourceExportCache(
      () async => Directory(p.join(root.path, 'cache')),
    );
    host = CommandHostDispatcher(
      resourceCommandHandlers(
        repository: repository,
        cache: cache,
        approvals: approvals,
      ),
    );
  });

  Future<CommandResult> run(String cmd, Map<String, Object?> args) =>
      host.dispatch(CommandRequest(command: 'resource.$cmd', arguments: args));
  Future<CommandResult> text(String name) => run('add', {
    'kind': 'text',
    'name': name,
    'text': 'some private notes',
    'tags': ['Brand'],
  });

  test('id first, ambiguous names, filters and scalar values', () async {
    final one = await text('Shared');
    final two = await text('shared');
    final id = one.data['id'];
    await text(id as String);
    expect((await run('get', {'ref': id})).data['name'], 'Shared');
    expect((await run('get', {'ref': id})).data['value'], {
      'text': 'some private notes',
    });
    final ambiguous = await run('get', {'ref': 'Shared'});
    expect(ambiguous.error?.code, 'ambiguousResource');
    expect(
      (ambiguous.error?.details['matches'] as List).map((r) => r['id']),
      unorderedEquals([id, two.data['id']]),
    );
    expect(
      (await run('get', {'ref': 'Shared', 'idOnly': true})).error?.code,
      'resourceNotFound',
    );
    expect(
      (await run('get', {'ref': 'absent'})).error?.code,
      'resourceNotFound',
    );
    final color = await run('add', {
      'kind': 'color',
      'name': 'Primary',
      'hex': '#AABBCC',
      'role': 'primary',
    });
    expect((await run('get', {'ref': color.data['id']})).data['value'], {
      'hex': '#AABBCC',
      'role': 'primary',
    });
    expect(
      ((await run('list', {
                'kind': 'text',
                'tags': ['brand'],
              })).data['resources']
              as List)
          .length,
      3,
    );
    available = false;
    expect((await run('list', {})).error?.code, 'resourceUnavailable');
  });

  test('validation, fonts, regular files and safe exports', () async {
    final logo = File(p.join(root.path, 'sample.png'))
      ..writeAsBytesSync([137, 80, 78, 71, 13, 10, 26, 10]);
    final input = {'kind': 'logo', 'name': 'sample', 'path': logo.path};
    final added = await run('add', input);
    final id = added.data['id'];
    final out = p.join(root.path, 'exports');
    for (final expected in ['sample.png', 'sample-1.png']) {
      final data = (await run('get', {'ref': id, 'out': out})).data;
      expect(data['path'], p.join(out, expected));
      expect(
        File(data['path'] as String).readAsBytesSync(),
        logo.readAsBytesSync(),
      );
    }
    final cached = (await run('get', {'ref': id})).data;
    expect(
      p.isWithin(
        p.join(root.path, 'cache', 'resource-exports'),
        cached['path'] as String,
      ),
      isTrue,
    );
    expect(cached['contentType'], 'image/png');
    expect(
      (await run('add', {...input, 'path': root.path})).error?.code,
      'invalidValue',
    );
    if (!Platform.isWindows) {
      final link = Link(p.join(root.path, 'link'))..createSync(logo.path);
      expect(
        (await run('add', {...input, 'path': link.path})).error?.code,
        'invalidValue',
      );
    }
    final font = File(p.join(root.path, 'fixture.ttf'))
      ..writeAsBytesSync([0, 1, 0, 0]);
    final args = {'kind': 'font', 'name': 'Font', 'path': font.path};
    expect((await run('add', args)).error?.code, 'invalidValue');
    final created = await run('add', {
      ...args,
      'family': 'Test Family',
      'style': 'Bold',
    });
    expect(
      (await run('get', {'ref': created.data['id']})).data['family'],
      'Test Family',
    );
    expect(
      (await run('add', {...input, 'kind': 'document'})).error?.code,
      'unsupportedFileType',
    );
    expect((await text(' ')).error?.code, 'invalidName');
    expect(
      (await run('list', {
        'tags': ['x', 'X'],
      })).error?.code,
      'invalidTags',
    );
    for (final code in ResourceFailureCode.values) {
      final failure = resourceFailure('resource.add', code);
      expect(
        resourceFailureMessages[failure.error!.code],
        failure.error!.message,
      );
    }
  });

  test('sweep clears only expired export directories', () async {
    final old = await cache.create(), fresh = await cache.create();
    final unrelated = Directory(p.join(old.parent.path, 'unrelated'))
      ..createSync();
    final loose = File(p.join(old.parent.path, 'export-unrelated'))
      ..writeAsStringSync('keep');
    final result = await Process.run('touch', [
      '-t',
      '200001010000',
      old.path,
      unrelated.path,
      loose.path,
    ]);
    expect(result.exitCode, 0);
    await cache.sweep();
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(unrelated.existsSync(), isTrue);
    expect(loose.existsSync(), isTrue);
  }, skip: Platform.isWindows);

  for (final approve in [false, true]) {
    test('remove waits for a decision, approved: $approve', () async {
      final id = (await text('Review me')).data['id'] as String;
      final pending = await run('remove', {
        'resourceId': id,
        'approvalTimeout': 0,
      });
      expect(pending.error?.code, 'approvalPending');
      await presenter.presented.future;
      final subject =
          presenter.requests.single.subject as CommandApprovalRemoveResource;
      expect(subject.kind, 'text');
      expect(subject.name, 'Review me');
      expect((await run('get', {'ref': id})).ok, isTrue);
      presenter.decide(
        approve
            ? CommandApprovalApproved(reviewedRevision: subject.version)
            : const CommandApprovalDenied(),
      );
      final result = await approvals.wait(
        pending.error!.details['id'] as String,
        timeout: const Duration(seconds: 2),
        command: 'resource.remove',
      );
      expect(result.ok, approve);
      if (approve) {
        expect(result.data, {'resourceId': id});
        expect((await run('get', {'ref': id})).error?.code, 'resourceNotFound');
      } else {
        expect(result.error?.code, 'approvalDenied');
        expect((await run('get', {'ref': id})).ok, isTrue);
      }
    });
  }

  test(
    'stale approval leaves updated content intact and requests fresh review',
    () async {
      final id = (await text('Old name')).data['id'] as String;
      final result = run('remove', {'resourceId': id});
      await presenter.presented.future;
      final version =
          (presenter.requests.single.subject as CommandApprovalRemoveResource)
              .version;
      await repo.update(id, name: 'New name');
      presenter.decide(CommandApprovalApproved(reviewedRevision: version));
      await presenter.reviewAgain.future.timeout(const Duration(seconds: 3));
      final refreshed =
          presenter.requests.last.subject as CommandApprovalRemoveResource;
      expect(refreshed.name, 'New name');
      expect(refreshed.version, greaterThan(version));
      presenter.decide(const CommandApprovalDenied());
      expect((await result).error?.code, 'approvalDenied');
      expect((await run('get', {'ref': id})).data['name'], 'New name');
    },
  );

  test('socket diagnostics omit resource content and paths', () async {
    final logs = <String>[];
    final server = CommandHostServer(
      runDirectory: p.join(root.path, 'run'),
      isWindows: Platform.isWindows,
      appVersion: () async => '1.1.7',
      dispatcher: host,
      diagnostics: AppDiagnostics.debug(writer: logs.add),
    );
    addTearDown(server.stop);
    await server.start();
    final client = CommandHostClient(runDirectory: p.join(root.path, 'run'));
    final values = {
      'kind': 'text',
      'name': 'private-name',
      'text': 'private-text',
      'tags': ['private-tag'],
      'description': 'private-description',
    };
    expect(
      (await client.execute(
        CommandRequest(command: 'resource.add', arguments: values),
      )).ok,
      isTrue,
    );
    await client.execute(
      CommandRequest(
        command: 'resource.get',
        arguments: {'ref': 'private-name', 'out': root.path},
      ),
    );
    await server.stop();
    final logged = jsonEncode(logs);
    expect(logged, contains('resource.get'));
    for (final secret in [
      'private-name',
      'private-text',
      'private-tag',
      'private-description',
      root.path,
    ]) {
      expect(logged, isNot(contains(secret)));
    }
  });
}
