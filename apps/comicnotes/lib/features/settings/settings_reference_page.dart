import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

double settingsHorizontalInset(double width) =>
    width < 560 ? CNSpace.sm : CNSpace.xl;

class SettingsSearchField extends StatelessWidget {
  const SettingsSearchField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.hint,
    required this.clearLabel,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hint, clearLabel;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    key: fieldKey,
    controller: controller,
    onChanged: onChanged,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search, size: 19),
      isDense: true,
      border: const OutlineInputBorder(borderRadius: CNRadius.control),
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: clearLabel,
              icon: const Icon(Icons.close),
              onPressed: () {
                controller.clear();
                onChanged('');
              },
            ),
    ),
  );
}

/// Reference pages opened from settings share their reading column and toolbar.
class SettingsReferencePage extends StatelessWidget {
  const SettingsReferencePage({
    super.key,
    required this.title,
    required this.body,
    this.search,
  });

  final String title;
  final Widget body;
  final SettingsSearchField? search;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
    return Scaffold(
      appBar:
          CNCompactWindowToolbar.available &&
              theme.platform == TargetPlatform.macOS
          ? CNCompactWindowToolbar(
              onBack: () => Navigator.maybePop(context),
              title: label,
              actions: const [],
            )
          : AppBar(title: label, centerTitle: true),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: LayoutBuilder(
              builder: (context, bounds) => Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: settingsHorizontalInset(bounds.maxWidth),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (search case final field?)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: CNSpace.md,
                          bottom: CNSpace.sm,
                        ),
                        child: field,
                      ),
                    Expanded(child: body),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsReferenceList extends StatelessWidget {
  const SettingsReferenceList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.emptyMessage,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) {
      return Center(child: Text(emptyMessage, textAlign: TextAlign.center));
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: CNSpace.xl),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: itemCount,
      itemBuilder: itemBuilder,
      separatorBuilder: (_, _) => const Divider(height: 1),
    );
  }
}

class SettingsReferenceRow extends StatelessWidget {
  const SettingsReferenceRow({
    super.key,
    required this.title,
    required this.onTap,
    this.summary,
  });

  final String title;
  final VoidCallback onTap;
  final String? summary;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final text = Theme.of(context).textTheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: CNSpace.sm,
        vertical: CNSpace.xs,
      ),
      minTileHeight: 48,
      shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
      title: Text(title, style: text.titleMedium),
      subtitle: summary == null
          ? null
          : Text(
              summary!,
              style: text.bodyMedium?.copyWith(color: palette.textSecondary),
            ),
      trailing: Icon(
        CupertinoIcons.chevron_right,
        size: 16,
        color: palette.textTertiary,
      ),
      onTap: () {
        FocusScope.of(context).unfocus();
        onTap();
      },
    );
  }
}
