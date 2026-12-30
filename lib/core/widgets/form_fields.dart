import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/formatters.dart';

/// A labeled text field with consistent spacing used throughout the forms.
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.prefixIcon,
    this.suffixText,
    this.keyboardType,
    this.validator,
    this.maxLines = 1,
    this.obscureText = false,
    this.inputFormatters,
    this.onChanged,
    this.initialValue,
    this.textInputAction,
    this.helperText,
    this.enabled = true,
    this.suffixIcon,
    this.textCapitalization = TextCapitalization.none,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;

  /// Small note under the field, e.g. where a pre-filled value came from.
  final String? helperText;
  final bool enabled;
  final IconData? prefixIcon;
  final String? suffixText;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;
  final int maxLines;
  final bool obscureText;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final String? initialValue;
  final TextInputAction? textInputAction;

  /// A control inside the field's end, e.g. the show-password eye.
  final Widget? suffixIcon;

  /// Keyboard hint, e.g. capital first letters for names.
  final TextCapitalization textCapitalization;

  /// Formatter that allows decimal numeric input only.
  static List<TextInputFormatter> get decimal => [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
      ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          initialValue: controller == null ? initialValue : null,
          keyboardType: keyboardType,
          validator: validator,
          maxLines: maxLines,
          obscureText: obscureText,
          inputFormatters: inputFormatters,
          onChanged: onChanged,
          textInputAction: textInputAction,
          textCapitalization: textCapitalization,
          enabled: enabled,
          decoration: InputDecoration(
            hintText: hint,
            helperText: helperText,
            helperMaxLines: 2,
            prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
            suffixText: suffixText,
            suffixIcon: suffixIcon,
          ),
        ),
      ],
    );
  }
}

/// A labeled dropdown wrapper.
class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
    this.prefixIcon,
    this.validator,
    this.itemTrailing,
  });

  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) itemLabel;
  final ValueChanged<T?> onChanged;
  final IconData? prefixIcon;
  final String? Function(T?)? validator;

  /// Optional trailing widget shown after each item's label — e.g. a status
  /// badge. Rendered both in the open menu and on the closed (selected) field.
  final Widget Function(T value)? itemTrailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          validator: validator,
          decoration: InputDecoration(
            prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
          ),
          items: items.map((e) {
            final trailing = itemTrailing?.call(e);
            return DropdownMenuItem<T>(
              value: e,
              child: trailing == null
                  ? Text(itemLabel(e), overflow: TextOverflow.ellipsis)
                  : Row(
                      children: [
                        Expanded(
                          child: Text(itemLabel(e),
                              overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 8),
                        trailing,
                      ],
                    ),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// An area field in hectares: type the area, or pick it from the list behind
/// the arrow, which writes it with one decimal (0.5, 3.0).
///
/// Bound to a [TextEditingController] like any text field, so a form reads
/// and validates the area as text, and a value filled in from a record (an
/// RSBSA lookup, an existing farm) shows as recorded, e.g. 1.25.
class FarmAreaField extends StatelessWidget {
  const FarmAreaField({
    super.key,
    required this.label,
    required this.controller,
    this.prefixIcon = Icons.crop_landscape,
    this.helperText,
    this.validator,
    this.onChanged,
    this.textInputAction,
    this.maxHa,
  });

  final String label;
  final TextEditingController controller;
  final IconData? prefixIcon;
  final String? helperText;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final TextInputAction? textInputAction;
  /// When set, only areas up to this are listed, plus this exact area when
  /// it falls between list steps (e.g. the 0.75 ha of land still free).
  /// Typing is not limited here; leave that to [validator].
  final double? maxHa;

  /// 0.1 to 5.0 ha in tenths (where most smallholdings fall), then to
  /// 10.0 ha in halves.
  static final List<double> options = [
    for (var i = 1; i <= 50; i++) i / 10,
    for (var i = 11; i <= 20; i++) i / 2,
  ];

  /// How a picked area is written in the field: one decimal, or two for an
  /// area that needs them (0.75).
  static String textOf(double ha) {
    final tenths = ha * 10;
    return (tenths - tenths.roundToDouble()).abs() < 1e-6
        ? ha.toStringAsFixed(1)
        : ha.toStringAsFixed(2);
  }

  /// How an area is listed in the menu.
  static String labelOf(double ha) => '${textOf(ha)} ha';

  double? get _current {
    final v = double.tryParse(controller.text.replaceAll(',', '').trim());
    return v == null || v <= 0 ? null : v;
  }

  void _pick(double ha) {
    final text = textOf(ha);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final max = maxHa;
    final listed = max == null
        ? options
        : [
            ...options.where((o) => o <= max + 1e-6),
            if (max > 0 && !options.any((o) => (o - max).abs() < 1e-6)) max,
          ];
    final onList = current == null
        ? null
        : listed.where((o) => (o - current).abs() < 1e-6).firstOrNull;
    return AppTextField(
      label: label,
      controller: controller,
      prefixIcon: prefixIcon,
      hint: 'e.g. 1.5',
      helperText: helperText,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: AppTextField.decimal,
      validator: validator,
      onChanged: onChanged,
      textInputAction: textInputAction,
      suffixIcon: PopupMenuButton<double>(
        tooltip: 'Choose an area',
        enabled: listed.isNotEmpty,
        icon: const Icon(Icons.arrow_drop_down),
        initialValue: onList,
        constraints: const BoxConstraints(minWidth: 120, maxHeight: 360),
        onSelected: _pick,
        itemBuilder: (_) => [
          for (final ha in listed)
            PopupMenuItem<double>(
              value: ha,
              child: Text(max != null && (ha - max).abs() < 1e-6
                  ? '${labelOf(ha)} (all available)'
                  : labelOf(ha)),
            ),
        ],
      ),
    );
  }
}

/// A labeled, tappable date field backed by `showDatePicker`.
class AppDateField extends StatelessWidget {
  const AppDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.firstDate,
    this.lastDate,
  });

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: value ?? now,
              firstDate: firstDate ?? DateTime(now.year - 2),
              lastDate: lastDate ?? DateTime(now.year + 3),
            );
            if (picked != null) onChanged(picked);
          },
          child: InputDecorator(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.calendar_today),
            ),
            child: Text(
              value == null ? 'Select date' : Fmt.date(value),
              style: TextStyle(
                color: value == null
                    ? Theme.of(context).hintColor
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
