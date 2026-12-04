import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:skilldeck_cli/skilldeck_protocol.dart'
    show resourceLibraryEnabled;
import 'package:skills_resources/skills_resources.dart';

import 'data/resource_repository.dart';

final resourceLibraryEnabledProvider = Provider<bool>(
  (ref) => resourceLibraryEnabled,
);

/// Bootstrap supplies the support directory. Embedded Apps can omit it.
final resourceSupportDirectoryProvider = Provider<Directory?>((ref) => null);

/// Owns one Library for the lifetime of the App's root provider scope.
final resourceRepositoryProvider =
    FutureProvider<ResourceResult<ResourceRepository>?>((ref) async {
      if (!ref.watch(resourceLibraryEnabledProvider)) return null;
      final support = ref.watch(resourceSupportDirectoryProvider);
      if (support == null) return null;
      final opening = ResourceRepository.open(support);
      ref.onDispose(() {
        unawaited(
          opening.then((result) async {
            if (result case ResourceSuccess(:final value)) await value.close();
          }),
        );
      });
      return opening;
    });

final resourceChangesProvider = StreamProvider<ResourceResult<List<Resource>>>((
  ref,
) {
  final repository = ref.watch(resourceRepositoryProvider.future);
  return repository.asStream().asyncExpand(
    (result) => switch (result) {
      ResourceSuccess(:final value) => value.watch(),
      ResourceFailure(:final code) => Stream.value(ResourceFailure(code)),
      null => const Stream.empty(),
    },
  );
});
