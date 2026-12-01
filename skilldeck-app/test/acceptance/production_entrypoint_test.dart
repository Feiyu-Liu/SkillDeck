import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('the production entrypoint contains no acceptance wiring', () {
    final source = File(p.join('lib', 'main.dart')).readAsStringSync();
    expect(source, isNot(contains('acceptance/')));
    expect(source, isNot(contains('main_acceptance.dart')));
    expect(
      source,
      isNot(matches(RegExp(r'm8|127\.0\.0\.1', caseSensitive: false))),
    );
  });
}
