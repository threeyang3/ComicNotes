import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

class PublicationDraft {
  const PublicationDraft({
    required this.series,
    required this.title,
    required this.author,
    required this.pageCount,
    required this.format,
  });

  final String series;
  final String title;
  final String author;
  final int pageCount;
  final DocumentFormat format;
}

Future<PublicationDraft?> requestPublicationDraft(BuildContext context) async {
  if (CNNativeForms.available) {
    final data = await CNNativeForms.show(
      title: tr('添加条目'),
      submit: tr('添加到书库'),
      message: tr('建立书目信息；阅读漫画请使用“导入漫画”。'),
      fields: [
        {'id': 'series', 'label': tr('系列名称'), 'required': true},
        {'id': 'title', 'label': tr('卷册名称'), 'required': true},
        {'id': 'author', 'label': tr('作者（可选）')},
        {
          'id': 'pages',
          'label': tr('页数'),
          'value': '1',
          'positiveInteger': true,
        },
        {
          'id': 'format',
          'label': tr('格式'),
          'value': 'cbz',
          'options': [
            for (final format in DocumentFormat.values)
              {'value': format.name, 'label': format.name.toUpperCase()},
          ],
        },
      ],
    );
    if (data == null) return null;
    return PublicationDraft(
      series: data['series'] as String,
      title: data['title'] as String,
      author: data['author'] as String,
      pageCount: int.parse(data['pages'] as String),
      format: DocumentFormat.values.byName(data['format'] as String),
    );
  }
  return showDialog<PublicationDraft>(
    context: context,
    builder: (_) => const AddPublicationDialog(),
  );
}

/// Resolve public titles from series metadata. A hidden series with the same
/// title must never absorb an entry added from the public library.
void addLibraryPublication(
  LibraryCatalog catalog,
  PublicationDraft values, {
  required bool Function(SeriesId) isPublic,
  PublicationType? publicationType,
}) {
  final now = DateTime.now().toUtc();
  final candidates = catalog is SqliteLibraryCatalog
      ? catalog.importableSeries()
      : catalog.browseEntries.map((entry) => entry.series);
  final key = values.series.toLowerCase();
  final series =
      candidates
          .where((s) => s.title.toLowerCase() == key && isPublic(s.id))
          .firstOrNull ??
      Series(
        id: SeriesId('series-${now.microsecondsSinceEpoch}'),
        title: values.series,
        author: values.author.isEmpty ? null : values.author,
      );
  final publicationId = PublicationId(
    'publication-${now.microsecondsSinceEpoch}',
  );
  catalog.add(
    LibraryEntry(
      series: series,
      publication: Publication(
        id: publicationId,
        seriesId: series.id,
        title: values.title,
        type: publicationType ?? PublicationType.volume,
      ),
      document: Document(
        id: DocumentId('document-${now.microsecondsSinceEpoch}'),
        format: values.format,
        title: values.title,
        pageCount: values.pageCount,
        createdAt: now,
      ),
    ),
  );
}

class AddPublicationDialog extends StatefulWidget {
  const AddPublicationDialog({super.key});

  @override
  State<AddPublicationDialog> createState() => _AddPublicationDialogState();
}

class _AddPublicationDialogState extends State<AddPublicationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _series = TextEditingController();
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _pages = TextEditingController(text: '1');
  DocumentFormat _format = DocumentFormat.cbz;

  @override
  void dispose() {
    _series.dispose();
    _title.dispose();
    _author.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(tr('添加条目')),
    content: SizedBox(
      width: 390,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_series, tr('系列名称')),
            const SizedBox(height: 12),
            _field(_title, tr('卷册名称')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _field(_author, tr('作者（可选）'), required: false)),
                const SizedBox(width: 12),
                SizedBox(
                  width: 98,
                  child: _field(_pages, tr('页数'), number: true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            CNDropdownButtonFormField<DocumentFormat>(
              initialValue: _format,
              decoration: InputDecoration(labelText: tr('格式')),
              items: DocumentFormat.values
                  .map(
                    (format) => DropdownMenuItem(
                      value: format,
                      child: Text(format.name.toUpperCase()),
                    ),
                  )
                  .toList(),
              onChanged: (format) => setState(() => _format = format!),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('添加到书库'))),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = true,
    bool number = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      if (required && (value == null || value.trim().isEmpty)) {
        return tr('请填写此项');
      }
      if (number && (int.tryParse(value ?? '') ?? 0) < 1) {
        return tr('请输入大于零的页数');
      }
      return null;
    },
  );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      PublicationDraft(
        series: _series.text.trim(),
        title: _title.text.trim(),
        author: _author.text.trim(),
        pageCount: int.parse(_pages.text),
        format: _format,
      ),
    );
  }
}
