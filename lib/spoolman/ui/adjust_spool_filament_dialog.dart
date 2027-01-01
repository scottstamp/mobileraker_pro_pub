/*
 * Copyright (c) 2024-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/ui/dialog/mobileraker_dialog.dart';
import 'package:common/util/extensions/number_format_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../dto/get_spool.dart';
import 'spool_tile.dart';

class AdjustSpoolFilamentArgs {
  const AdjustSpoolFilamentArgs({required this.machineUUID, required this.spool});

  final String machineUUID;
  final GetSpool spool;
}

enum _Mode {
  weight('g'),
  length('mm'),
  measured(AdjustSpoolFilamentDialog.measuredUnit);

  const _Mode(this.unit);

  /// The unit of the amount in the response of the dialog
  final String unit;
}

/// Asks how much filament to book on the spool of its [AdjustSpoolFilamentArgs]: an amount that was used (negative:
/// given back) as weight or length, or the weight of the spool on a scale.
///
/// Confirmed with `(amount, unit)`, the unit is `g`, `mm` or [measuredUnit] for a gross weight in g. Booking it is up
/// to the caller.
class AdjustSpoolFilamentDialog extends HookWidget {
  const AdjustSpoolFilamentDialog({super.key, required this.request, required this.completer});

  /// The unit of a measured gross weight in the dialog's response.
  static const measuredUnit = 'measured';

  final DialogRequest request;
  final DialogCompleter completer;

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);
    final spool = (request.data as AdjustSpoolFilamentArgs).spool;
    final numberFormat = spoolmanWeightFormat(context);

    final mode = useState(_Mode.weight);
    final input = useTextEditingController();
    final amount = double.tryParse(useValueListenable(input).text.trim().replaceAll(',', '.'));
    final measured = mode.value == _Mode.measured;

    // What Spoolman subtracts from a measured weight, in its order of preference
    final (double? tare, String? tareSource) = switch (spool) {
      GetSpool(:final spoolWeight?) => (spoolWeight, 'spool'),
      GetSpool(filament: final filament) when filament.spoolWeight != null => (filament.spoolWeight, 'filament'),
      GetSpool(filament: final filament) when filament.vendor?.spoolWeight != null => (
        filament.vendor!.spoolWeight,
        'vendor',
      ),
      _ => (null, null),
    };
    final initialWeight = spool.initialWeight ?? spool.filament.weight;

    final String? blocked = switch (measured) {
      true when tare == null => tr('dialogs.adjust_spool_filament.measured.no_tare'),
      true when initialWeight == null => tr('dialogs.adjust_spool_filament.measured.no_initial_weight'),
      _ => null,
    };
    final String? error = switch (amount) {
      final value? when measured && value <= 0 => tr('dialogs.adjust_spool_filament.measured.positive'),
      _ => null,
    };
    final valid = blocked == null && error == null && amount != null && (measured || amount != 0);

    final String? helper;
    if (measured && tare != null && initialWeight != null) {
      helper = [
        tr(
          'dialogs.adjust_spool_filament.measured.tare',
          args: [
            numberFormat.format(tare),
            tr('dialogs.adjust_spool_filament.measured.tare_source.$tareSource'),
          ],
        ),
        if (amount != null && amount > 0)
          tr(
            'dialogs.adjust_spool_filament.measured.remaining',
            // Spoolman never books more than the spool holds
            args: [numberFormat.format((amount - tare).clamp(0, initialWeight))],
          ),
      ].join('\n');
    } else if (!measured && spool.remainingWeight != null) {
      helper = tr(
        'bottom_sheets.select_spool.remaining',
        args: [numberFormat.formatGrams(spool.remainingWeight!)],
      );
    } else {
      helper = null;
    }

    void submit() {
      if (valid) completer(DialogResponse.confirmed((amount, mode.value.unit)));
    }

    return MobilerakerDialog(
      actionText: tr('dialogs.adjust_spool_filament.submit_label'),
      onAction: valid ? submit : null,
      dismissText: MaterialLocalizations.of(context).cancelButtonLabel,
      onDismiss: () => completer(DialogResponse.aborted()),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('dialogs.adjust_spool_filament.title', style: themeData.textTheme.headlineSmall).tr(),
            const SizedBox(height: 8),
            Text(
              measured ? 'dialogs.adjust_spool_filament.measured.subtitle' : 'dialogs.adjust_spool_filament.subtitle',
              style: themeData.textTheme.bodySmall,
            ).tr(),
            const SizedBox(height: 16),
            SegmentedButton<_Mode>(
              showSelectedIcon: false,
              segments: [
                for (final it in _Mode.values)
                  ButtonSegment(value: it, label: Text('dialogs.adjust_spool_filament.mode.${it.name}').tr()),
              ],
              selected: {mode.value},
              onSelectionChanged: (selection) => mode.value = selection.single,
            ),
            const SizedBox(height: 16),
            if (blocked != null)
              Text(blocked, style: themeData.textTheme.bodySmall?.copyWith(color: themeData.colorScheme.error))
            else
              TextField(
                controller: input,
                autofocus: true,
                keyboardType: TextInputType.numberWithOptions(decimal: true, signed: !measured),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,-]'))],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: tr(
                    measured
                        ? 'dialogs.adjust_spool_filament.measured.input_label'
                        : 'dialogs.adjust_spool_filament.input_label',
                  ),
                  suffixText: mode.value == _Mode.length ? 'mm' : 'g',
                  helperText: helper,
                  helperMaxLines: 3,
                  errorText: error,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
