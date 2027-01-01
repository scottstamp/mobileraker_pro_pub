/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/ui/components/spool_widget.dart';
import 'package:common/util/extensions/number_format_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/get_vendor.dart';

/// Weights in the Spoolman lists: at most one decimal, `750 g`, `1.3 kg`.
NumberFormat spoolmanWeightFormat(BuildContext context) =>
    NumberFormat.decimalPattern(context.locale.toStringWithSeparator())..maximumFractionDigits = 1;

/// The hex color of a filament for a [SpoolWidget], which only takes `RRGGBB` and `AARRGGBB`.
String? spoolmanSpoolColor(String? colorHex) => switch (colorHex?.length) {
  6 || 8 => colorHex,
  _ => null,
};

/// The color of a filament, null if it has none (or one that can not be read).
Color? spoolmanColor(String? colorHex) {
  final value = switch (colorHex?.length) {
    6 => int.tryParse('FF$colorHex', radix: 16),
    8 => int.tryParse(colorHex!, radix: 16),
    _ => null,
  };
  return value == null ? null : Color(value);
}

/// `Prusament – Galaxy Black`, the manufacturer only if the filament has one.
String spoolmanFilamentName(GetFilament filament) =>
    [?filament.vendor?.name, filament.name ?? '#${filament.id}'].join(' – ');

/// A spool in a list: what is on it, where it is and how much of it is left.
class SpoolTile extends StatelessWidget {
  const SpoolTile({
    super.key,
    required this.spool,
    this.onTap,
    this.active = false,
    this.selected = false,
    this.showFilament = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final GetSpool spool;
  final VoidCallback? onTap;

  /// The spool is the active one of the printer
  final bool active;

  /// The spool is shown in the details next to the list
  final bool selected;

  /// False in a list that is all about one filament: the spool is then only told apart by its ID and location
  final bool showFilament;

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;
    final numberFormat = spoolmanWeightFormat(context);
    final filament = spool.filament;

    final total = spool.initialWeight ?? filament.weight;
    final progress = spool.progress;

    final subtitle = [
      if (showFilament) [?filament.vendor?.name, ?filament.material].join(' – '),
      ?spool.location,
      if (!showFilament) ?spool.lotNr,
    ].where((it) => it.isNotEmpty).join(' · ');

    return SpoolmanEntry(
      onTap: onTap,
      selected: selected,
      padding: padding,
      leading: SpoolWidget(color: spoolmanSpoolColor(filament.colorHex), height: showFilament ? 40 : 32),
      title: SpoolmanEntryTitle(id: spool.id, name: showFilament ? filament.name : null),
      titleTrailing: active
          ? Tooltip(
              message: tr('bottom_sheets.select_spool.active'),
              child: Icon(Icons.check_circle, size: 18, color: colorScheme.primary),
            )
          : null,
      subtitle: subtitle.isEmpty ? null : subtitle,
      bottom: progress == null
          ? null
          : LinearProgressIndicator(
              value: progress.clamp(0, 1).toDouble(),
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
            ),
      trailing: spool.remainingWeight == null && total == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (spool.remainingWeight != null)
                  Text(
                    tr('bottom_sheets.select_spool.remaining', args: [numberFormat.formatGrams(spool.remainingWeight!)]),
                    style: themeData.textTheme.bodyMedium,
                  ),
                if (total != null)
                  Text(
                    tr('bottom_sheets.select_spool.of_total', args: [numberFormat.formatGrams(total)]),
                    style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
    );
  }
}

/// A filament in a list.
class FilamentTile extends StatelessWidget {
  const FilamentTile({super.key, required this.filament, this.onTap, this.selected = false, this.padding});

  final GetFilament filament;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final numberFormat = spoolmanWeightFormat(context);
    final subtitle = [?filament.vendor?.name, ?filament.material].join(' – ');

    return SpoolmanEntry(
      onTap: onTap,
      selected: selected,
      padding: padding,
      leading: SpoolWidget(color: spoolmanSpoolColor(filament.colorHex), height: 40),
      title: SpoolmanEntryTitle(id: filament.id, name: filament.name),
      subtitle: subtitle.isEmpty ? null : subtitle,
      trailing: filament.weight == null
          ? null
          : Text(numberFormat.formatGrams(filament.weight!), style: themeData.textTheme.bodyMedium),
    );
  }
}

/// A manufacturer in a list.
class VendorTile extends StatelessWidget {
  const VendorTile({super.key, required this.vendor, this.onTap, this.selected = false, this.padding});

  final GetVendor vendor;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SpoolmanEntry(
      onTap: onTap,
      selected: selected,
      padding: padding,
      leading: SizedBox(width: 18, child: Icon(Icons.factory_outlined, color: colorScheme.onSurfaceVariant)),
      title: SpoolmanEntryTitle(id: vendor.id, name: vendor.name),
      subtitle: vendor.comment?.isNotEmpty == true ? vendor.comment : null,
    );
  }
}

/// `#12 Galaxy Black`: the ID every entity of Spoolman has, followed by its name if it has one.
class SpoolmanEntryTitle extends StatelessWidget {
  const SpoolmanEntryTitle({super.key, required this.id, this.name});

  final int id;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final hasName = name?.isNotEmpty == true;

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '#$id',
            // Without a name the ID is all there is to tell the entry apart
            style: hasName ? TextStyle(color: themeData.colorScheme.onSurfaceVariant) : null,
          ),
          if (hasName) TextSpan(text: ' $name'),
        ],
      ),
      style: themeData.textTheme.titleMedium,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// The row all Spoolman lists are made of.
class SpoolmanEntry extends StatelessWidget {
  const SpoolmanEntry({
    super.key,
    required this.leading,
    required this.title,
    this.titleTrailing,
    this.subtitle,
    this.bottom,
    this.trailing,
    this.onTap,
    this.selected = false,
    EdgeInsets? padding,
  }) : padding = padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 8);

  final Widget leading;
  final Widget title;

  /// Shown right after the title, e.g. a marker
  final Widget? titleTrailing;
  final String? subtitle;

  /// Shown below title and subtitle, e.g. a progress bar
  final Widget? bottom;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;

    return Material(
      color: selected ? colorScheme.secondaryContainer.withValues(alpha: 0.6) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: title),
                        if (titleTrailing != null) ...[const SizedBox(width: 6), titleTrailing!],
                      ],
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (bottom != null) Padding(padding: const EdgeInsets.only(top: 6), child: bottom),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
