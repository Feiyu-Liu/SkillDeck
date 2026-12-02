import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'resource_models.dart';

const _png = 'image/png';
const _jpeg = 'image/jpeg';
const _webp = 'image/webp';
const _gif = 'image/gif';
const _heic = 'image/heic';
const _svg = 'image/svg+xml';
const _pdf = 'application/pdf';
const _docx =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const _pptx =
    'application/vnd.openxmlformats-officedocument.presentationml.presentation';
const _xlsx =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

const _extensions = {
  '.png': _png,
  '.jpg': _jpeg,
  '.jpeg': _jpeg,
  '.webp': _webp,
  '.gif': _gif,
  '.heic': _heic,
  '.svg': _svg,
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.pdf': _pdf,
  '.docx': _docx,
  '.pptx': _pptx,
  '.xlsx': _xlsx,
  '.md': 'text/markdown',
  '.markdown': 'text/markdown',
  '.txt': 'text/plain',
  '.csv': 'text/csv',
  '.json': 'application/json',
};

const _allowed = {
  ResourceKind.logo: {_png, _jpeg, _webp, _svg},
  ResourceKind.image: {_png, _jpeg, _webp, _gif, _heic},
  ResourceKind.font: {'font/ttf', 'font/otf', 'font/woff', 'font/woff2'},
  ResourceKind.document: {
    _pdf,
    _docx,
    _pptx,
    _xlsx,
    'text/markdown',
    'text/plain',
    'text/csv',
    'application/json',
  },
};

final _svgRoot = RegExp(
  r'^(?:\s|<\?xml\s[^?]*\?>|<!--[\s\S]*?-->|<!DOCTYPE\s+svg\b[^>\[]*>)*<svg(?:\s|/?>)',
);

Future<String?> detectResourceType(
  File file,
  String name,
  ResourceKind kind,
) async {
  final handle = await file.open();
  final List<int> prefix;
  try {
    prefix = await handle.read(4096);
  } finally {
    await handle.close();
  }

  bool matches(List<int> bytes, [int offset = 0]) {
    if (prefix.length < offset + bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (prefix[offset + i] != bytes[i]) return false;
    }
    return true;
  }

  bool starts(String value, [int offset = 0]) =>
      matches(value.codeUnits, offset);
  final declared = _extensions[p.extension(name).toLowerCase()];
  final String? detected;
  if (matches(const [137, 80, 78, 71, 13, 10, 26, 10])) {
    detected = _png;
  } else if (matches(const [255, 216, 255])) {
    detected = _jpeg;
  } else if (starts('RIFF') && starts('WEBP', 8)) {
    detected = _webp;
  } else if (starts('GIF87a') || starts('GIF89a')) {
    detected = _gif;
  } else if (starts('ftyp', 4) &&
      ['heic', 'heix', 'hevc', 'hevx'].any((brand) => starts(brand, 8))) {
    detected = _heic;
  } else if (matches(const [0, 1, 0, 0]) ||
      (starts('true') &&
          prefix.length >= 12 &&
          (prefix[4] != 0 || prefix[5] != 0))) {
    detected = 'font/ttf';
  } else if (starts('OTTO')) {
    detected = 'font/otf';
  } else if (starts('wOFF')) {
    detected = 'font/woff';
  } else if (starts('wOF2')) {
    detected = 'font/woff2';
  } else if (starts('%PDF-')) {
    detected = _pdf;
  } else if (matches(const [0x50, 0x4b, 0x03, 0x04])) {
    detected = kind == ResourceKind.document ? await _officeType(file) : null;
  } else if (_svgRoot.hasMatch(utf8.decode(prefix, allowMalformed: true))) {
    detected = _svg;
  } else {
    detected = await _textType(file, declared);
  }

  // Recognized conflicting extensions would mislabel the exported copy.
  if (declared != null && declared != detected) return null;
  return _allowed[kind]?.contains(detected) == true ? detected : null;
}

Future<String?> _officeType(File file) async {
  final input = InputFileStream(file.path);
  try {
    // Inspect names in the ZIP directory without inflating any entries.
    final directory = ZipDirectory()..read(input);
    final names = directory.fileHeaders.map((entry) => entry.filename).toSet();
    if (!names.contains('[Content_Types].xml')) return null;
    final types = [
      if (names.contains('word/document.xml')) _docx,
      if (names.contains('ppt/presentation.xml')) _pptx,
      if (names.contains('xl/workbook.xml')) _xlsx,
    ];
    return types.length == 1 ? types.single : null;
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  } finally {
    await input.close();
  }
}

Future<String?> _textType(File file, String? declared) async {
  final chunks = file.openRead().transform(utf8.decoder);
  try {
    if (declared == 'application/json') {
      await chunks.transform(json.decoder).drain<void>();
      return declared;
    }
    if (declared != 'text/plain' &&
        declared != 'text/csv' &&
        declared != 'text/markdown') {
      return null;
    }
    final controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]');
    return await chunks.any(controls.hasMatch) ? null : declared;
  } on FormatException {
    return null;
  }
}
