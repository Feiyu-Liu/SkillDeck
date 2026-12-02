import 'dart:io';

enum ResourceKind { logo, image, font, color, text, document }

enum ResourceFailureCode {
  invalidName,
  invalidTags,
  invalidValue,
  unsupportedFileType,
  fileTooLarge,
  notFound,
  ioFailure,
}

sealed class ResourceResult<T> {
  const ResourceResult();
}

final class ResourceSuccess<T> extends ResourceResult<T> {
  const ResourceSuccess(this.value);

  final T value;
}

final class ResourceFailure<T> extends ResourceResult<T> {
  const ResourceFailure(this.code);

  final ResourceFailureCode code;
}

/// A caller-supplied value. A file input is copied into the Library.
sealed class ResourceInput {
  const ResourceInput();
}

final class ResourceFileInput extends ResourceInput {
  const ResourceFileInput(this.source, {this.family, this.style});

  final File source;
  final String? family;
  final String? style;
}

sealed class ResourceValue {
  const ResourceValue();
}

final class ResourceFileValue extends ResourceValue {
  const ResourceFileValue({
    required this.sha256,
    required this.size,
    required this.contentType,
    required this.fileName,
    this.family,
    this.style,
  });

  final String sha256;
  final int size;
  final String contentType;
  final String fileName;
  final String? family;
  final String? style;
}

final class ResourceColor extends ResourceValue implements ResourceInput {
  const ResourceColor(this.hex, {this.role});

  final String hex;
  final String? role;
}

final class ResourceText extends ResourceValue implements ResourceInput {
  const ResourceText(this.text);

  final String text;
}

final class Resource {
  Resource({
    required this.id,
    required this.kind,
    required this.name,
    required this.description,
    required List<String> tags,
    required this.value,
    required this.version,
    required this.updatedAt,
  }) : tags = List.unmodifiable(tags);

  final String id;
  final ResourceKind kind;
  final String name;
  final String? description;
  final List<String> tags;
  final ResourceValue value;
  final int version;
  final DateTime updatedAt;
}
