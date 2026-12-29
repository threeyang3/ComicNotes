import 'package:flutter/cupertino.dart'
    show
        CupertinoCheckbox,
        CupertinoSwitch,
        CupertinoRadio,
        CupertinoSlidingSegmentedControl,
        CupertinoIcons;
import 'package:flutter/material.dart';

import 'adaptive_menu.dart';
import 'tokens.dart';

bool _usesWorkspaceControls(BuildContext context) =>
    CNTheme.usesDesktopControls(context) || CNTheme.usesTouchLayout(context);

const _minTouchSize = BoxConstraints(
  minWidth: CNLayout.minTouchTarget,
  minHeight: CNLayout.minTouchTarget,
);

class CNDropdownButton<T> extends StatelessWidget {
  const CNDropdownButton({
    super.key,
    required this.items,
    required this.onChanged,
    this.value,
    this.hint,
    this.disabledHint,
    this.underline,
    this.isExpanded = false,
    this.isDense = false,
    this.style,
    this.icon,
    this.padding,
  });
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final T? value;
  final Widget? hint, disabledHint, underline, icon;
  final bool isExpanded, isDense;
  final TextStyle? style;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (!_usesWorkspaceControls(context)) {
      return DropdownButton<T>(
        items: items,
        onChanged: onChanged,
        value: value,
        hint: hint,
        disabledHint: disabledHint,
        underline: underline,
        isExpanded: isExpanded,
        isDense: isDense,
        style: style,
        icon: icon,
        padding: padding,
      );
    }
    final choices = items ?? const [];
    final selected = choices.indexWhere((item) => item.value == value);
    final label = selected >= 0
        ? choices[selected].child
        : onChanged == null && disabledHint != null
        ? disabledHint!
        : hint ?? const SizedBox.shrink();
    return CNPopupMenuButton<int>(
      enabled: onChanged != null && choices.isNotEmpty,
      initialValue: selected < 0 ? null : selected,
      padding: EdgeInsets.zero,
      onSelected: (index) => onChanged?.call(choices[index].value),
      itemBuilder: (_) => [
        for (var index = 0; index < choices.length; index++)
          CheckedPopupMenuItem<int>(
            value: index,
            checked: index == selected,
            enabled: choices[index].enabled,
            onTap: choices[index].onTap,
            child: choices[index].child,
          ),
      ],
      child: DefaultTextStyle.merge(
        style: style ?? Theme.of(context).textTheme.bodyMedium,
        child: Container(
          constraints: CNTheme.usesTouchLayout(context) ? _minTouchSize : null,
          padding:
              padding ??
              EdgeInsets.symmetric(horizontal: 8, vertical: isDense ? 4 : 8),
          child: Row(
            mainAxisSize: isExpanded ? MainAxisSize.max : MainAxisSize.min,
            children: [
              if (isExpanded)
                Expanded(child: label)
              else
                Flexible(child: label),
              const SizedBox(width: 8),
              icon ??
                  const Icon(CupertinoIcons.chevron_up_chevron_down, size: 13),
            ],
          ),
        ),
      ),
    );
  }
}

/// Selecting a null-valued item is different from dismissing the popup. The
/// internal menu uses indexes and maps back to values only after selection.
class CNDropdownButtonFormField<T> extends FormField<T> {
  CNDropdownButtonFormField({
    super.key,
    T? initialValue,
    T? value,
    required List<DropdownMenuItem<T>>? items,
    required this.onChanged,
    InputDecoration decoration = const InputDecoration(),
    bool isExpanded = false,
    bool isDense = true,
    Widget? hint,
    Widget? disabledHint,
    TextStyle? style,
    super.validator,
    super.onSaved,
    super.autovalidateMode,
  }) : super(
         initialValue: initialValue ?? value,
         enabled: onChanged != null,
         builder: (field) {
           final state = field as _CNDropdownButtonFormFieldState<T>;
           final effectiveDecoration = decoration.applyDefaults(
             Theme.of(field.context).inputDecorationTheme,
           );
           final enabled = onChanged != null && (items?.isNotEmpty ?? false);
           final decorationHint = effectiveDecoration.hintText == null
               ? null
               : Text(effectiveDecoration.hintText!);
           final effectiveHint = hint ?? decorationHint;
           final effectiveDisabledHint = disabledHint ?? effectiveHint;
           final hasSelection =
               items?.any((item) => item.value == field.value) ?? false;
           final hasHint = enabled
               ? effectiveHint != null
               : effectiveDisabledHint != null;
           return Focus(
             canRequestFocus: false,
             skipTraversal: true,
             child: Builder(
               builder: (context) => InputDecorator(
                 decoration: effectiveDecoration.copyWith(
                   enabled: enabled,
                   errorText: field.errorText,
                   // The dropdown draws its own hint, including when disabled.
                   hintText: effectiveDecoration.hintText == null ? null : '',
                 ),
                 isFocused: Focus.of(context).hasFocus,
                 isEmpty: !hasSelection && !hasHint,
                 child: DropdownButtonHideUnderline(
                   child: CNDropdownButton<T>(
                     value: field.value,
                     items: items,
                     isExpanded: isExpanded,
                     isDense: isDense,
                     padding: EdgeInsets.zero,
                     hint: effectiveHint,
                     disabledHint: effectiveDisabledHint,
                     style: style,
                     onChanged: enabled ? state.didChange : null,
                   ),
                 ),
               ),
             ),
           );
         },
       );

  final ValueChanged<T?>? onChanged;

  @override
  FormFieldState<T> createState() => _CNDropdownButtonFormFieldState<T>();
}

class _CNDropdownButtonFormFieldState<T> extends FormFieldState<T> {
  CNDropdownButtonFormField<T> get _dropdown =>
      widget as CNDropdownButtonFormField<T>;

  @override
  void didChange(T? value) {
    super.didChange(value);
    _dropdown.onChanged?.call(value);
  }

  @override
  void didUpdateWidget(CNDropdownButtonFormField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      setValue(widget.initialValue);
    }
  }

  @override
  void reset() {
    super.reset();
    _dropdown.onChanged?.call(value);
  }
}

class CNCheckboxListTile extends CheckboxListTile {
  const CNCheckboxListTile({
    super.key,
    required super.value,
    required super.onChanged,
    super.title,
    super.subtitle,
    super.secondary,
    super.controlAffinity,
    super.contentPadding,
    super.dense,
    super.selected,
    super.tristate,
    super.activeColor,
    super.autofocus,
    super.shape,
    super.tileColor,
  });

  @override
  Widget build(BuildContext context) {
    if (!_usesWorkspaceControls(context)) return super.build(context);
    final colors = Theme.of(context).colorScheme;
    final check = CupertinoCheckbox(
      value: value,
      onChanged: onChanged,
      tristate: tristate,
      activeColor: activeColor ?? colors.primary,
      checkColor: activeColor == null && onChanged != null
          ? colors.onPrimary
          : null,
      autofocus: autofocus,
    );
    final leading = controlAffinity != ListTileControlAffinity.trailing;
    return MergeSemantics(
      child: ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        dense: dense,
        selected: selected,
        shape: shape,
        tileColor: tileColor,
        enabled: onChanged != null,
        leading: leading ? check : secondary,
        trailing: leading ? secondary : check,
        onTap: onChanged == null
            ? null
            : () => onChanged!(
                tristate
                    ? switch (value) {
                        false => true,
                        true => null,
                        null => false,
                      }
                    : value != true,
              ),
      ),
    );
  }
}

class CNSwitchListTile extends SwitchListTile {
  const CNSwitchListTile({
    super.key,
    required super.value,
    required super.onChanged,
    super.title,
    super.subtitle,
    super.secondary,
    super.controlAffinity,
    super.contentPadding,
    super.dense,
    super.selected,
    super.autofocus,
    super.shape,
    super.tileColor,
  });

  @override
  Widget build(BuildContext context) {
    if (!_usesWorkspaceControls(context)) return super.build(context);
    final control = CupertinoSwitch(
      value: value,
      onChanged: onChanged,
      autofocus: autofocus,
    );
    final leading = controlAffinity == ListTileControlAffinity.leading;
    return MergeSemantics(
      child: ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        dense: dense,
        selected: selected,
        shape: shape,
        tileColor: tileColor,
        enabled: onChanged != null,
        leading: leading ? control : secondary,
        trailing: leading ? secondary : control,
        onTap: onChanged == null ? null : () => onChanged!(!value),
      ),
    );
  }
}

class CNRadioListTile<T> extends StatelessWidget {
  const CNRadioListTile({
    super.key,
    required this.value,
    this.title,
    this.subtitle,
    this.secondary,
    this.contentPadding,
    this.dense,
    this.enabled,
    this.toggleable = false,
    this.controlAffinity = ListTileControlAffinity.platform,
  });
  final T value;
  final Widget? title, subtitle, secondary;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense, enabled;
  final bool toggleable;
  final ListTileControlAffinity controlAffinity;

  @override
  Widget build(BuildContext context) {
    if (!_usesWorkspaceControls(context)) {
      return RadioListTile<T>(
        value: value,
        title: title,
        subtitle: subtitle,
        secondary: secondary,
        contentPadding: contentPadding,
        dense: dense,
        enabled: enabled,
        toggleable: toggleable,
        controlAffinity: controlAffinity,
      );
    }
    final group = RadioGroup.maybeOf<T>(context);
    final active = enabled != false && group != null;
    final radio = CupertinoRadio<T>(
      value: value,
      enabled: active,
      toggleable: toggleable,
    );
    final leading = controlAffinity != ListTileControlAffinity.trailing;
    return MergeSemantics(
      child: ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        dense: dense,
        enabled: active,
        leading: leading ? radio : secondary,
        trailing: leading ? secondary : radio,
        onTap: !active
            ? null
            : () => group.onChanged(
                toggleable && group.groupValue == value ? null : value,
              ),
      ),
    );
  }
}

class CNSegmentedButton<T extends Object> extends StatelessWidget {
  const CNSegmentedButton({
    super.key,
    required this.segments,
    required this.selected,
    this.onSelectionChanged,
    this.showSelectedIcon = true,
    this.multiSelectionEnabled = false,
    this.emptySelectionAllowed = false,
    this.style,
  });
  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;
  final bool showSelectedIcon, multiSelectionEnabled, emptySelectionAllowed;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    if (!_usesWorkspaceControls(context) ||
        multiSelectionEnabled ||
        emptySelectionAllowed) {
      return SegmentedButton<T>(
        segments: segments,
        selected: selected,
        onSelectionChanged: onSelectionChanged,
        showSelectedIcon: showSelectedIcon,
        multiSelectionEnabled: multiSelectionEnabled,
        emptySelectionAllowed: emptySelectionAllowed,
        style: style,
      );
    }
    final touch = CNTheme.usesTouchLayout(context);
    return CupertinoSlidingSegmentedControl<T>(
      groupValue: selected.firstOrNull,
      disabledChildren: {
        for (final segment in segments)
          if (!segment.enabled || onSelectionChanged == null) segment.value,
      },
      children: {
        for (final segment in segments)
          segment.value: Container(
            constraints: touch ? _minTouchSize : null,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (segment.icon != null)
                  IconTheme.merge(
                    data: const IconThemeData(size: 16),
                    child: segment.icon!,
                  ),
                if (segment.icon != null && segment.label != null)
                  const SizedBox(width: 6),
                if (segment.label != null) Flexible(child: segment.label!),
              ],
            ),
          ),
      },
      onValueChanged: (value) {
        if (value != null) onSelectionChanged?.call({value});
      },
    );
  }
}
