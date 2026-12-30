part of 'rich_message.dart';

class PromptField {
  const PromptField(
    this.label, {
    this.hint,
    this.initial,
    this.options,
    this.optional = false,
  });
  final String label;
  final String? hint, initial;
  final List<String>? options;
  final bool optional;

  Map<String, Object?> toJson() => {
    'label': label,
    if (hint != null) 'hint': hint,
    if (initial != null) 'initial': initial,
    if (options != null) 'options': options,
    if (optional) 'optional': true,
  };
}

class PromptForm {
  const PromptForm(
    this.title,
    this.fields, {
    this.intro,
    this.outro,
    this.prompt = false,
  });
  final bool prompt;
  final String title;
  final String? intro, outro;
  final List<PromptField> fields;

  Map<String, Object?> toJson(String id) => {
    'type': 'prompt-form',
    'id': id,
    'title': title,
    if (prompt) 'prompt': true,
    if (intro != null) 'intro': intro,
    if (outro != null) 'outro': outro,
    'fields': [for (final field in fields) field.toJson()],
  };

  static RichMessage? read(String id, Map data) {
    bool valid(Object? s, int n) =>
        s is String &&
        s.isNotEmpty &&
        s.length <= n &&
        s.trim() == s &&
        !_unsafeChoice.hasMatch(s);
    if (!_richId.hasMatch(id)) return null;
    final title = data['title'], items = data['fields'];
    final intro = data['intro'], outro = data['outro'];
    if (data.containsKey('prompt') && data['prompt'] is! bool) return null;
    if (!valid(title, 48) ||
        items is! List ||
        items.isEmpty ||
        items.length > 8 ||
        intro != null && !valid(intro, 320) ||
        outro != null && !valid(outro, 320))
      return null;
    final fields = <PromptField>[];
    final labels = <String>{};
    for (final item in items) {
      if (item is! Map) return null;
      final label = item['label'],
          hint = item['hint'],
          initial = item['initial'],
          options = item['options'],
          optional = item['optional'];
      if (!valid(label, 24) ||
          !labels.add(label as String) ||
          hint != null && !valid(hint, 80) ||
          initial != null && !valid(initial, 120) ||
          optional != null && optional is! bool ||
          options != null &&
              (options is! List ||
                  options.length < 2 ||
                  options.length > 12 ||
                  !options.every((s) => valid(s, 48)) ||
                  options.toSet().length != options.length))
        return null;
      fields.add(
        PromptField(
          label,
          hint: hint as String?,
          initial: initial as String?,
          options: options == null
              ? null
              : List<String>.unmodifiable(options as List),
          optional: optional as bool? ?? false,
        ),
      );
    }
    final form = PromptForm(
      title as String,
      List.unmodifiable(fields),
      prompt: data['prompt'] == true,
      intro: intro as String?,
      outro: outro as String?,
    );
    return RichMessage.card(
      id: id,
      templateId: 'prompt-form',
      name: '填空卡',
      title: form.title,
      note: '',
      form: form,
    );
  }
}
