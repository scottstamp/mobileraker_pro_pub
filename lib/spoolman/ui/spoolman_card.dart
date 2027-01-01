/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/service/moonraker/klippy_service.dart';
import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/ui/components/async_guard.dart';
import 'package:common/util/extensions/async_ext.dart';
import 'package:common/util/extensions/number_format_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../service/ui/pro_sheet_type.dart';
import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/get_vendor.dart';
import '../service/spoolman_service.dart';
import 'spool_list_entry_shimmer.dart';
import 'spool_tile.dart';

/// The active spool of the machine, the one Moonraker books the used filament on, and the way to pick another one.
/// Hidden if the Moonraker of the machine has no Spoolman.
class SpoolmanCard extends ConsumerWidget {
  const SpoolmanCard({super.key, required this.machineUUID});

  static Widget preview() => const _Preview();

  final String machineUUID;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncGuard(
      animate: true,
      debugLabel: 'SpoolmanCard-$machineUUID',
      toGuard: klipperProvider(machineUUID).selectAs((data) => data.hasSpoolmanComponent),
      childOnData: _ActiveSpoolCard(machineUUID: machineUUID),
    );
  }
}

class _ActiveSpoolCard extends ConsumerWidget {
  const _ActiveSpoolCard({required this.machineUUID});

  final String machineUUID;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeSpool = ref.watch(activeSpoolProvider(machineUUID));

    void selectSpool() => ref
        .read(bottomSheetServiceProvider)
        .show(BottomSheetConfig(type: ProSheetType.selectSpoolman, data: machineUUID));

    return _CardLayout(
      onSelectSpool: selectSpool,
      child: switch (activeSpool) {
        AsyncValue(hasValue: true, value: final spool?) => _ActiveSpool(spool: spool, onTap: selectSpool),
        AsyncValue(hasValue: true) => const _Message(text: 'pages.dashboard.control.spoolman_card.no_spool'),
        AsyncError(:final error) => _Message(
          text: 'pages.dashboard.control.spoolman_card.provider_error_title',
          details: '$error',
          isError: true,
        ),
        _ => const SpoolListEntryShimmer(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
      },
    );
  }
}

class _CardLayout extends StatelessWidget {
  const _CardLayout({required this.onSelectSpool, required this.child});

  final VoidCallback? onSelectSpool;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.album_outlined),
              title: const Text('pages.dashboard.control.spoolman_card.title').tr(),
              trailing: TextButton(
                onPressed: onSelectSpool,
                child: const Text('pages.dashboard.control.spoolman_card.select_spool').tr(),
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _ActiveSpool extends StatelessWidget {
  const _ActiveSpool({required this.spool, required this.onTap});

  final GetSpool spool;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final numberFormat = spoolmanWeightFormat(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SpoolTile(spool: spool, onTap: onTap),
        Padding(
          // In line with the name of the spool
          padding: const EdgeInsets.only(left: 46, right: 16),
          child: Text(
            tr('pages.dashboard.control.spoolman_card.used', args: [numberFormat.formatGrams(spool.usedWeight)]),
            style: themeData.textTheme.bodySmall?.copyWith(color: themeData.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.details, this.isError = false});

  /// A translation key
  final String text;
  final String? details;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final color = isError ? themeData.colorScheme.error : themeData.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center, style: themeData.textTheme.bodyMedium?.copyWith(color: color)).tr(),
          if (details != null)
            Text(
              details!,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: themeData.textTheme.bodySmall?.copyWith(color: color),
            ),
        ],
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final registered = DateTime(2026);
    final spool = GetSpool(
      id: 12,
      registered: registered,
      filament: GetFilament(
        id: 3,
        registered: registered,
        name: 'Galaxy Black',
        vendor: GetVendor(id: 1, registered: registered, name: 'Prusament'),
        material: 'PETG',
        density: 1.27,
        diameter: 1.75,
        weight: 1000,
        colorHex: '3D3E3D',
      ),
      remainingWeight: 742,
      usedWeight: 258,
      usedLength: 86000,
      location: 'Dry box',
      archived: false,
    );

    return _CardLayout(onSelectSpool: null, child: _ActiveSpool(spool: spool, onTap: null));
  }
}
