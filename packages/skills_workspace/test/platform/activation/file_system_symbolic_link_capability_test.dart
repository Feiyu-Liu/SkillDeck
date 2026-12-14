import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:skills_workspace/src/platform/activation/file_system_symbolic_link_capability.dart';
import 'package:test/test.dart';

void main() {
  test('probes beside the target and cleans all temporary artifacts', () async {
    final root = await Directory.systemTemp.createTemp(
      'skills-workspace-link-capability-',
    );
    addTearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    final supported = await const FileSystemSymbolicLinkCapability()
        .supportsSymbolicLinks(path.join(root.path, 'not-created', 'skills'));

    if (!Platform.isWindows) {
      expect(supported, isTrue);
    }
    expect(await root.list().toList(), isEmpty);
  });

  test('Windows capability matches actual directory link creation', () async {
    final root = await Directory.systemTemp.createTemp('link-check-');
    addTearDown(() => root.delete(recursive: true));
    final supported = await const FileSystemSymbolicLinkCapability()
        .supportsSymbolicLinks(root.path);
    expect(await root.list().toList(), isEmpty);
    final target = Directory(path.join(root.path, 'actual-target'));
    final link = Link(path.join(root.path, 'actual-link'));
    await target.create();
    var created = false;
    try {
      await link.create(target.path);
      created = true;
    } on FileSystemException {
      // The result below records the host capability when link creation is
      // denied by Windows policy.
    }
    expect(supported, created);
    if (created) {
      expect(await FileSystemEntity.isLink(link.path), isTrue);
      expect(
        await Directory(link.path).resolveSymbolicLinks(),
        await target.resolveSymbolicLinks(),
      );
    }
  }, skip: Platform.isWindows ? false : 'Requires Windows link policy');
}
