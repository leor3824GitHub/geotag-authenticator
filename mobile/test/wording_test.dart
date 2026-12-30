import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app text declares no verdict', () {
    final verdicts = RegExp(
      r'fraud|fake project|guilty|ghost project|\b(?:peke|pineke|pandaraya|dinaya|korap|kurakot|katiwalian|magnanakaw)',
      caseSensitive: false,
    );
    final sources = Directory('lib').listSync(recursive: true).whereType<File>();
    expect(sources, isNotEmpty);
    for (final source in [...sources, File('README.md')]) {
      expect(verdicts.hasMatch(source.readAsStringSync()), isFalse, reason: source.path);
    }
  });
}
