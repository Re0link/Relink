import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'ui_translations.dart';

enum AppLanguage {
  zh('中文'),
  en('English'),
  ja('日本語'),
  es('Español'),
  fr('Français'),
  de('Deutsch'),
  ru('Русский'),
  pt('Português');

  const AppLanguage(this.label);
  final String label;
  Locale get locale => Locale(name);
  static AppLanguage parse(Object? id) =>
      values.firstWhere((v) => v.name == id, orElse: () => zh);
  static AppLanguage of(BuildContext context) =>
      Localizations.of<AppLanguage>(context, AppLanguage) ?? zh;
  static final locales = List<Locale>.unmodifiable(values.map((v) => v.locale));
  static const delegate = _LanguageDelegate();

  String text(String source, [List<Object?>? args]) {
    // Only UI keys are localized. Never scan message bodies or user-supplied values.
    final pattern = this == zh
        ? source
        : uiTranslations[source]?[index - 1] ?? source;
    if (args == null) return pattern;
    return pattern.replaceAllMapped(
      _slot,
      (m) => args[int.parse(m[1]!)].toString(),
    );
  }

  static final _slot = RegExp(r'\{(\d+)\}');
}

class _LanguageDelegate extends LocalizationsDelegate<AppLanguage> {
  const _LanguageDelegate();
  @override
  bool isSupported(Locale locale) => AppLanguage.locales.contains(locale);
  @override
  Future<AppLanguage> load(Locale locale) =>
      SynchronousFuture(AppLanguage.parse(locale.languageCode));
  @override
  bool shouldReload(_LanguageDelegate old) => false;
}

String uiLabel(BuildContext context, String source, [List<Object?>? args]) =>
    AppLanguage.of(context).text(source, args);

String? uiOptional(BuildContext context, String? value) =>
    value == null ? null : uiLabel(context, value);
