import 'dart:io';

import 'package:skills_resources/skills_resources.dart';
import 'package:skills_resources/src/resource_file_store.dart';
import 'package:skills_resources/src/resource_library.dart';

Future<void> main(List<String> args) async {
  final point = FileCommitPoint.values.byName(args[2]);
  final opened = await openResourceLibrary(
    Directory(args[0]),
    onFileCommit: (current) {
      if (current == point) exit(91);
    },
  );
  if (opened case ResourceSuccess(:final value)) {
    await value.addFile(
      kind: ResourceKind.image,
      name: 'Interrupted import',
      file: ResourceFileInput(File(args[1])),
    );
    await value.close();
  }
  exitCode = 2;
}
