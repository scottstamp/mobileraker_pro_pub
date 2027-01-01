/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';

import 'package:common/util/extensions/object_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/get_extra_field.dart';
import '../dto/spoolman_entity_type_enum.dart';
import '../dto/spoolman_extra_type_enum.dart';
import '../service/spoolman_service.dart';
import 'property_with_title.dart';

/// The value of an extra field. Spoolman stores them as JSON: `"\"text\""`, `"12.5"`, `"[1, 2]"`, `"true"`.
/// Null without a value, a value that is no JSON is taken as text.
Object? decodeExtraValue(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    return jsonDecode(raw);
  } on FormatException {
    return raw;
  }
}

/// The value of the extra [field] as text, null if there is nothing to show.
String? formatExtraValue(BuildContext context, GetExtraField field, String? raw) {
  final value = decodeExtraValue(raw);
  final locale = context.locale.toStringWithSeparator();
  final numberFormat = NumberFormat.decimalPattern(locale);

  final text = switch (value) {
    null || '' => null,
    final bool flag => flag ? '✓' : '✗',
    final num number => numberFormat.format(number),
    final List list when list.isEmpty => null,
    final List list when field.fieldType == SpoolmanExtraType.choice => list.join(', '),
    // A range, one of its ends may be open
    final List list => list.map((it) => it is num ? numberFormat.format(it) : '…').join(' – '),
    final String text when field.fieldType == SpoolmanExtraType.datetime =>
      DateTime.tryParse(text)?.let((it) => DateFormat.yMMMd(locale).add_Hm().format(it.toLocal())) ?? text,
    _ => '$value',
  };
  if (text == null) return null;

  return field.unit?.isNotEmpty == true && value is! bool ? '$text ${field.unit}' : text;
}

/// The values of the extra fields (the custom fields set up in Spoolman) of a spool, filament or manufacturer.
/// Nothing if Spoolman has no extra fields for the [type].
class ExtraFieldsView extends ConsumerWidget {
  const ExtraFieldsView({super.key, required this.machineUUID, required this.type, this.extra});

  final String machineUUID;
  final SpoolmanEntityType type;
  final Map<String, String>? extra;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fields = ref.watch(spoolmanExtraFieldsProvider(machineUUID, type)).value;
    if (fields == null || fields.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final field in fields)
          Padding(
            padding: const EdgeInsets.only(left: 8.0, right: 8.0, top: 4.0),
            child: PropertyWithTitle.text(
              title: field.name,
              property: formatExtraValue(context, field, extra?[field.key]) ?? '–',
            ),
          ),
      ],
    );
  }
}
