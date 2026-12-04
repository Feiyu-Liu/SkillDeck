import 'package:flutter_md/flutter_md.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_manager/features/skills/presentation/skill_reading_text.dart';

void main() {
  test('description wraps within paragraphs', () {
    expect(
      reflowSkillDescription('visit\r\nand read pages\n \nNext.\n'),
      'visit and read pages\n\nNext.',
    );
  });

  test('folds prose and draft prose without changing structural blocks', () {
    const source =
        'Use **bsk**\nwith a browser.  \nNext\\\nline.\n\n- first\n- second\n\n~~~sh\na\nb\n~~~';
    final doc = const MarkdownSourceParser().parse(source);
    final changes = skillReadingReplacements(doc, {});
    expect(
      doc.applyReplacements(changes),
      'Use **bsk** with a browser.\nNext\nline.\n\n- first\n- second\n\n~~~sh\na\nb\n~~~',
    );
    final id = doc.blocks.first.id;
    expect(skillReadingReplacements(doc, {id: 'Translated\nparagraph.'}), {
      id: 'Translated paragraph.',
    });
    expect(doc.source, source);
  });
}
