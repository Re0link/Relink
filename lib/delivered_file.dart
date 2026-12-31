class DeliveredFile {
  const DeliveredFile._(
    this.id,
    this.name,
    this.size,
    this.source,
    this.preview,
    this.items,
  );
  final String id, name;
  final int size;
  final String? source, preview;
  final List<DeliveredFile> items;

  String get ext => name.split('.').last.toLowerCase();
  bool get isMarkdown => ext == 'md' || ext == 'markdown';
  String get label => switch (ext) {
    'docx' || 'doc' => 'Word 文档',
    'xlsx' || 'xls' => 'Excel 表格',
    'pptx' || 'ppt' => '演示文稿',
    'txt' => '纯文本',
    'zip' || '7z' || 'rar' => '压缩包',
    'md' || 'markdown' => 'Markdown',
    'html' || 'htm' => '网页',
    'csv' || 'tsv' => '电子表格',
    _ =>
      name.contains('.') && ext.isNotEmpty && ext.length <= 8
          ? ext.toUpperCase()
          : '文件',
  };
  String get description {
    final bytes = switch (size) {
      < 1024 => '$size B',
      < 1048576 => '${(size / 1024).toStringAsFixed(1)} KB',
      _ => '${(size / 1048576).toStringAsFixed(1)} MB',
    };
    return items.isNotEmpty
        ? '${items.length} 个文件 · $bytes'
        : '$label · $bytes';
  }

  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]',
  );
  static DeliveredFile? read(Object? value, {bool child = false}) {
    if (value case {
      'id': final String id,
      'name': final String name,
      'size': final int size,
    }) {
      if (!_id.hasMatch(id) ||
          name.isEmpty ||
          name.trim() != name ||
          name.length > 220 ||
          name.startsWith('.') ||
          _unsafe.hasMatch(name) ||
          size < 0 ||
          size > 129 * 1024 * 1024)
        return null;
      final raw = value['items'];
      final items = <DeliveredFile>[];
      if (raw != null) {
        if (child ||
            raw is! List ||
            raw.isEmpty ||
            raw.length > 12 ||
            !name.toLowerCase().endsWith('.zip'))
          return null;
        for (final member in raw) {
          final file = read(member, child: true);
          if (file == null) return null;
          items.add(file);
        }
      }
      final src = value['source'], preview = value['preview'];
      if (src != null && (src is! String || !_id.hasMatch(src))) return null;
      if (preview != null && (preview is! String || preview.length > 240))
        return null;
      return DeliveredFile._(
        id,
        name,
        size,
        src as String?,
        preview as String?,
        List.unmodifiable(items),
      );
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'size': size,
    'source': ?source,
    'preview': ?preview,
    if (items.isNotEmpty) 'items': [for (final file in items) file.toJson()],
  };
}
