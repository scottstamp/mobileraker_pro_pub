/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/get_extra_field.dart';
import '../dto/spoolman_entity_type_enum.dart';
import '../dto/spoolman_extra_type_enum.dart';
import '../service/spoolman_service.dart';
import 'extra_fields_view.dart';

const _defaultPrefix = 'extra_';

/// The extra fields (the custom fields set up in Spoolman) of a spool, filament or manufacturer as fields of the
/// [FormBuilder] around it. Nothing is shown if Spoolman has no extra fields for the [type].
///
/// The value of every form field is the value Spoolman stores: JSON as text, null for no value. Read them from the
/// values of the form with [ExtraFieldsFormExtension.extractExtraFields].
///
/// Spoolman replaces all extra values of an entity whenever one is sent. So every value in [extraValues] is part of
/// the form, also while the fields are not known (yet), and a field that was not touched keeps its value to the
/// letter.
class ExtraFieldsFormSection extends ConsumerWidget {
  const ExtraFieldsFormSection({
    super.key,
    required this.machineUUID,
    required this.type,
    this.extraValues,
    required this.header,
  });

  final String machineUUID;
  final SpoolmanEntityType type;

  /// The values of the entity that is edited, null for a new one: its fields start with their defaults.
  final Map<String, String>? extraValues;
  final Widget header;

  /// A new entity starts with the default of the field, an existing one only has the values it was given.
  String? _initialValue(GetExtraField field) => extraValues == null ? field.defaultValue : extraValues![field.key];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fields = ref.watch(spoolmanExtraFieldsProvider(machineUUID, type)).value ?? const <GetExtraField>[];
    final known = {for (final field in fields) field.key};

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fields.isNotEmpty) header,
        for (final field in fields)
          FormBuilderField<String>(
            key: ValueKey(field.key),
            name: '$_defaultPrefix${field.key}',
            initialValue: _initialValue(field),
            builder: (state) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _ExtraFieldInput(field: field, initialValue: _initialValue(field), onChanged: state.didChange),
            ),
          ),
        // Values without a (loaded) field are kept as they are
        for (final MapEntry(:key, :value) in (extraValues ?? const <String, String>{}).entries)
          if (!known.contains(key))
            FormBuilderField<String>(
              key: ValueKey(key),
              name: '$_defaultPrefix$key',
              initialValue: value,
              builder: (_) => const SizedBox.shrink(),
            ),
      ],
    );
  }
}

extension ExtraFieldsFormExtension on Map<String, dynamic> {
  /// The values of the extra fields among the values of a form, by the key of their field. Fields without a value
  /// are left out, which is how Spoolman knows them.
  Map<String, String> extractExtraFields({String prefix = _defaultPrefix}) => {
    for (final MapEntry(:key, :value) in entries)
      if (key.startsWith(prefix) && value is String && value.isNotEmpty) key.substring(prefix.length): value,
  };
}

/// The input for one extra field. [onChanged] gets the value the way Spoolman stores it, null for no value.
class _ExtraFieldInput extends HookWidget {
  const _ExtraFieldInput({required this.field, required this.initialValue, required this.onChanged});

  final GetExtraField field;
  final String? initialValue;
  final ValueChanged<String?> onChanged;

  static final _numberInput = FilteringTextInputFormatter.allow(RegExp(r'[0-9.,-]'));

  static num? _parse(String text, {required bool integer}) {
    final number = num.tryParse(text.trim().replaceAll(',', '.'));
    return integer ? number?.round() : number;
  }

  void _change(Object? value) => onChanged(switch (value) {
    null || '' => null,
    final List list when list.every((it) => it == null) => null,
    _ => jsonEncode(value),
  });

  InputDecoration get _decoration =>
      InputDecoration(labelText: field.name, suffixText: field.unit?.isNotEmpty == true ? field.unit : null);

  @override
  Widget build(BuildContext context) {
    final initial = useMemoized(() => decodeExtraValue(initialValue));

    switch (field.fieldType) {
      case SpoolmanExtraType.text:
        final controller = useTextEditingController(text: initial is String ? initial : initial?.toString());
        return TextField(controller: controller, decoration: _decoration, onChanged: _change);

      case SpoolmanExtraType.integer || SpoolmanExtraType.float:
        final integer = field.fieldType == SpoolmanExtraType.integer;
        final controller = useTextEditingController(text: initial is num ? '$initial' : null);
        return TextField(
          controller: controller,
          decoration: _decoration,
          keyboardType: TextInputType.numberWithOptions(decimal: !integer, signed: true),
          inputFormatters: [_numberInput],
          onChanged: (text) => _change(_parse(text, integer: integer)),
        );

      case SpoolmanExtraType.integerRange || SpoolmanExtraType.floatRange:
        final integer = field.fieldType == SpoolmanExtraType.integerRange;
        final range = initial is List ? initial : const [];
        final from = useTextEditingController(text: range.elementAtOrNull(0) is num ? '${range[0]}' : null);
        final to = useTextEditingController(text: range.elementAtOrNull(1) is num ? '${range[1]}' : null);
        void changed(String _) => _change([_parse(from.text, integer: integer), _parse(to.text, integer: integer)]);

        Widget end(TextEditingController controller, InputDecoration decoration) => Expanded(
          child: TextField(
            controller: controller,
            decoration: decoration,
            keyboardType: TextInputType.numberWithOptions(decimal: !integer, signed: true),
            inputFormatters: [_numberInput],
            onChanged: changed,
          ),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            end(from, InputDecoration(labelText: field.name)),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12), child: Text('–')),
            end(to, InputDecoration(suffixText: field.unit?.isNotEmpty == true ? field.unit : null)),
          ],
        );

      case SpoolmanExtraType.boolean:
        final checked = useState(initial == true);
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(field.name),
          value: checked.value,
          onChanged: (value) {
            checked.value = value;
            _change(value);
          },
        );

      case SpoolmanExtraType.choice when field.multiChoice == true:
        final selected = useState(<String>{if (initial is List) ...initial.whereType<String>()});
        return InputDecorator(
          decoration: InputDecoration(labelText: field.name, border: InputBorder.none),
          child: Wrap(
            spacing: 8,
            children: [
              for (final choice in {...?field.choices, ...selected.value})
                FilterChip(
                  label: Text(choice),
                  selected: selected.value.contains(choice),
                  onSelected: (isSelected) {
                    selected.value = {
                      // In the order of the field
                      for (final other in {...?field.choices, ...selected.value})
                        if (other == choice ? isSelected : selected.value.contains(other)) other,
                    };
                    _change(selected.value.toList());
                  },
                ),
            ],
          ),
        );

      case SpoolmanExtraType.choice:
        final selected = useState(initial is String ? initial : null);
        return DropdownButtonFormField<String>(
          initialValue: selected.value,
          decoration: _decoration,
          isExpanded: true,
          items: [
            const DropdownMenuItem(child: Text('–')),
            // A value that is no choice (anymore) stays selectable, so that it is not lost by opening the form
            for (final choice in {...?field.choices, ?selected.value})
              DropdownMenuItem(value: choice, child: Text(choice)),
          ],
          onChanged: (value) {
            selected.value = value;
            _change(value);
          },
        );

      case SpoolmanExtraType.datetime:
        final date = useState(initial is String ? DateTime.tryParse(initial)?.toLocal() : null);
        final format = DateFormat.yMMMd(context.locale.toStringWithSeparator()).add_Hm();
        final controller = useTextEditingController();
        useEffect(() {
          controller.text = date.value == null ? '' : format.format(date.value!);
          return null;
        }, [date.value]);

        Future<void> pick() async {
          final now = DateTime.now();
          final day = await showDatePicker(
            context: context,
            initialDate: date.value ?? now,
            firstDate: DateTime(2000),
            lastDate: DateTime(now.year + 20),
          );
          if (day == null || !context.mounted) return;
          final time = await showTimePicker(
            context: context,
            initialTime: TimeOfDay.fromDateTime(date.value ?? now),
          );
          if (time == null) return;

          final picked = DateTime(day.year, day.month, day.day, time.hour, time.minute);
          date.value = picked;
          _change(picked.toUtc().toIso8601String());
        }

        return TextField(
          controller: controller,
          readOnly: true,
          onTap: pick,
          decoration: _decoration.copyWith(
            suffixIcon: date.value == null
                ? const Icon(Icons.event)
                : IconButton(
                    tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      date.value = null;
                      _change(null);
                    },
                  ),
          ),
        );
    }
  }
}
