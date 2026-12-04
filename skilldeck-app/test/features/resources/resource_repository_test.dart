import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_manager/features/resources/data/resource_repository.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';
import 'package:skills_resources/skills_resources.dart';

void main() {
  test(
    'composes one Resource Library inside the App support directory',
    () async {
      final support = await Directory.systemTemp.createTemp(
        'resource-repository-',
      );
      addTearDown(() => support.delete(recursive: true));

      final repo = (await ResourceRepository.open(
        support,
      ) as ResourceSuccess<ResourceRepository>).value;
      await repo.addText(
        name: 'Company description',
        value: const ResourceText('Private text.'),
      );
      await repo.close();

      final container = ProviderContainer(
        overrides: [
          resourceLibraryEnabledProvider.overrideWithValue(true),
          resourceSupportDirectoryProvider.overrideWithValue(support),
        ],
      );
      addTearDown(container.dispose);
      final opening = container.read(resourceRepositoryProvider.future);
      expect(container.read(resourceRepositoryProvider.future), same(opening));
      final composed =
          (await opening as ResourceSuccess<ResourceRepository>).value;
      addTearDown(composed.close);
      final resources =
          (await composed.list() as ResourceSuccess<List<Resource>>).value;
      expect(resources.single.name, 'Company description');
      container.listen(resourceChangesProvider, (_, _) {});
      final watched = (await container.read(
        resourceChangesProvider.future,
      ) as ResourceSuccess<List<Resource>>).value;
      expect(watched.single.id, resources.single.id);
      expect(
        await File(p.join(support.path, 'Resources', 'resources.sqlite'))
            .exists(),
        isTrue,
      );
      expect(
        await Directory(p.join(support.path, 'Resources', 'files')).exists(),
        isTrue,
      );
    },
  );
}
