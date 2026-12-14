import 'dart:async';
import 'dart:io';

import 'package:skills_workspace/src/domain/source_descriptor.dart';
import 'package:skills_workspace/src/infrastructure/git_transport/git_source_transport.dart';
import 'package:skills_workspace/src/infrastructure/git_transport/system_git_source_transport.dart';

Future<void> main(List<String> args) async {
  final transport = SystemGitSourceTransport(
    commandTimeout: const Duration(seconds: 10),
  );
  final result = await transport.fetchBare(
    GitSourceDescriptor(locator: args[0]),
    repositoryPath: args[1],
    disabledHooksPath: args[2],
    cancellation: _NeverCancelled(),
  );
  final source = result.valueOrNull;
  if (source == null) {
    final failure = result.failureOrNull!;
    if (failure.context.containsKey('developerTools')) exitCode = 1;
    stdout.write(failure.code.name);
    return;
  }
  stdout.write(source.resolvedRevision);
  await transport.dispose(source);
}

final class _NeverCancelled implements GitCancellationSignal {
  @override
  bool get isCancelled => false;
  @override
  final Future<void> whenCancelled = Completer<void>().future;
}
