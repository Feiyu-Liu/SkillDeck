import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_resources/skills_resources.dart';

/// App-owned access to the Device's Resource Library.
final class ResourceRepository {
  ResourceRepository._(this._library);

  final ResourceLibrary _library;

  static Future<ResourceResult<ResourceRepository>> open(
    Directory support,
  ) async {
    return switch (await ResourceLibrary.open(
      Directory(p.join(support.path, 'Resources')),
    )) {
      ResourceSuccess(:final value) => ResourceSuccess(
        ResourceRepository._(value),
      ),
      ResourceFailure(:final code) => ResourceFailure(code),
    };
  }

  ResourceLibrary get syncLibrary => _library;

  Future<void> close() => _library.close();

  Future<ResourceResult<List<Resource>>> list({
    ResourceKind? kind,
    List<String> tags = const [],
  }) => _library.list(kind: kind, tags: tags);

  Future<ResourceResult<Resource>> get(String id) => _library.get(id);

  Future<ResourceResult<List<Resource>>> findByName(String name) =>
      _library.findByName(name);

  Stream<ResourceResult<List<Resource>>> watch() => _library.watch();

  Future<ResourceResult<Resource>> addFile({
    required ResourceKind kind,
    required String name,
    required ResourceFileInput file,
    String? description,
    List<String> tags = const [],
  }) => _library.addFile(
    kind: kind,
    name: name,
    file: file,
    description: description,
    tags: tags,
  );

  Future<ResourceResult<Resource>> addColor({
    required String name,
    required ResourceColor value,
    String? description,
    List<String> tags = const [],
  }) => _library.addColor(
    name: name,
    value: value,
    description: description,
    tags: tags,
  );

  Future<ResourceResult<Resource>> addText({
    required String name,
    required ResourceText value,
    String? description,
    List<String> tags = const [],
  }) => _library.addText(
    name: name,
    value: value,
    description: description,
    tags: tags,
  );

  Future<ResourceResult<Resource>> update(
    String id, {
    String? name,
    String? description,
    bool clearDescription = false,
    List<String>? tags,
    ResourceInput? value,
  }) => clearDescription || description != null
      ? _library.update(
          id,
          name: name,
          description: clearDescription ? null : description,
          tags: tags,
          value: value,
        )
      : _library.update(id, name: name, tags: tags, value: value);

  Future<ResourceResult<void>> remove(String id) => _library.remove(id);

  Future<ResourceResult<bool>> removeIfVersion(String id, int version) =>
      _library.removeIfVersion(id, expectedVersion: version);

  Future<ResourceResult<String>> export(String id, Directory directory) =>
      _library.export(id, directory);
}
