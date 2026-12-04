import 'package:flutter_md/flutter_md.dart';

final _paragraphBreak = RegExp(r'\n[ \t]*\n(?:[ \t]*\n)*');
final _lineBreak = RegExp(r'\r\n?|\n');

String reflowSkillDescription(String description) => description
    .trim()
    .replaceAll(_lineBreak, '\n')
    .split(_paragraphBreak)
    .map(
      (paragraph) => paragraph.split('\n').map((line) => line.trim()).join(' '),
    )
    .join('\n\n');

/// Fold prose only after parsing so code, lists and translation IDs survive.
Map<MarkdownBlockId, String> skillReadingReplacements(
  MarkdownSourceDocument document,
  Map<MarkdownBlockId, String> draft,
) {
  final replacements = {...draft};
  for (final block in document.blocks) {
    if (block.block is! MD$Paragraph) continue;
    final source = draft[block.id] ?? block.source;
    final lines = source.split(_lineBreak);
    if (lines.length < 2) continue;
    final prose = StringBuffer();
    for (final (index, line) in lines.indexed) {
      if (index == lines.length - 1 ||
          line.startsWith('    ') ||
          line.startsWith('\t')) {
        prose.write(line);
        if (index < lines.length - 1) prose.writeln();
      } else if (line.endsWith(r'\')) {
        prose.writeln(line.substring(0, line.length - 1));
      } else if (line.endsWith('  ') ||
          lines[index + 1].startsWith('    ') ||
          lines[index + 1].startsWith('\t')) {
        prose.writeln(line.trimRight());
      } else {
        prose.write('${line.trimRight()} ');
      }
    }
    final folded = prose.toString();
    if (folded != source) replacements[block.id] = folded;
  }
  return replacements;
}
