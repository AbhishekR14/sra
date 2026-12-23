import 'l10n_texts.dart';

enum Language {
  english('en', 'English'),
  hindi('hi', 'हिन्दी'),
  kannada('kn', 'ಕನ್ನಡ');

  const Language(this.code, this.label);
  final String code, label;
}

/// The language this phone or browser shows. Change it through the store, which also saves it.
Language language = Language.english;

String _pick(String english, (String, String)? other) => switch (language) {
      Language.english => english,
      Language.hindi => other?.$1 ?? english,
      Language.kannada => other?.$2 ?? english,
    };

String _fill(String text, List<Object> values) =>
    text.replaceAllMapped(RegExp(r'\{(\d)\}'), (m) => '${values[int.parse(m[1]!)]}');

/// Translates a text written in the app. Unknown ones, such as a tag someone typed, stay as they are.
String tr(String text, [List<Object> values = const []]) => _fill(_pick(text, texts[text]), values);

/// Translates a finished message from the server, which may have numbers or names filled in already.
String trServer(String text) {
  if (language == Language.english) return text;
  final exact = serverTexts[text] ?? texts[text];
  if (exact != null) return _pick(text, exact);
  for (final MapEntry(key: template, value: translation) in serverTexts.entries) {
    if (!template.contains('{0}')) continue;
    final match = RegExp('^${template.split('{0}').map(RegExp.escape).join('(.+)')}\$').firstMatch(text);
    if (match != null) return _fill(_pick(text, translation), [match[1]!]);
  }
  return text;
}
