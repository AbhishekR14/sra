import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sra/l10n.dart';
import 'package:sra/l10n_texts.dart';
import 'package:sra/widgets.dart';

void main() {
  tearDown(() => language = Language.english);

  test('every text in the app is translated', () {
    final call = RegExp(r"""\btr\(\s*(?:'((?:[^'\\]|\\.)*)'|"([^"]*)")""");
    var found = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      for (final m in call.allMatches(file.readAsStringSync())) {
        final text = (m[1] ?? m[2]!).replaceAll(r"\'", "'");
        expect(texts, contains(text), reason: file.path);
        found++;
      }
    }
    expect(found, greaterThan(300));
    expect(texts, contains(iphoneHint));
    expect(texts, contains(blockedHint));
    for (final tag in tagSuggestions) {
      expect(texts, contains(tag));
    }
  });

  test('every error message of the server is translated', () {
    final call = RegExp(r"""(?:fail\(\d+, |message: |error: |(?:min|max)\([\w. *]+, |refine\(.*, )'([A-Z][^']+)'""");
    var found = 0;
    for (final file in Directory('../server').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.ts') || file.path.contains('/test/')) continue;
      for (final m in call.allMatches(file.readAsStringSync())) {
        expect(serverTexts.containsKey(m[1]) || texts.containsKey(m[1]), isTrue, reason: '${file.path}: ${m[1]}');
        found++;
      }
    }
    expect(found, greaterThan(50));
  });

  test('translations keep the same blanks to fill in', () {
    List<String> blanks(String s) => [for (final m in RegExp(r'\{\d\}').allMatches(s)) m[0]!]..sort();
    for (final MapEntry(key: english, value: (hindi, kannada)) in {...texts, ...serverTexts}.entries) {
      expect(blanks(hindi), blanks(english), reason: english);
      expect(blanks(kannada), blanks(english), reason: english);
      expect(hindi, matches(RegExp('[\u0900-\u097F]')), reason: english);
      expect(kannada, matches(RegExp('[\u0C80-\u0CFF]')), reason: english);
    }
  });

  test('choosing a language', () {
    expect(tr('Reject {0}?', ['Asha {1}']), 'Reject Asha {1}?');
    language = Language.hindi;
    expect(tr('Save'), 'सेव करें');
    expect(tr('Block captain'), 'Block captain');
    language = Language.kannada;
    expect(trServer('Too many attempts. Try again in 12 minutes.'), contains('12 ನಿಮಿಷ'));
    expect(trServer('You are about 1.4 km from the venue. You can check in only at the venue.'), contains('1.4 ಕಿ.ಮೀ'));
    expect(trServer('Something new'), 'Something new');
  });
}
