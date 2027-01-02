/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'dart:convert';

import 'package:common/data/dto/config/config_file.dart';
import 'package:common/data/dto/files/gcode_file.dart';
import 'package:common/data/dto/machine/print_state_enum.dart';
import 'package:common/service/moonraker/printer_service.dart';
import 'package:common/service/payment_service.dart';
import 'package:common/ui/components/async_guard.dart';
import 'package:common/ui/components/simple_error_widget.dart';
import 'package:common/util/extensions/async_ext.dart';
import 'package:common/util/extensions/build_context_extension.dart';
import 'package:common/util/extensions/number_format_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../service/ui/pro_routes.dart';
import '../data/model/gcode_structure.dart';
import '../gcode_layer_renderer.dart';
import '../gcode_parser.dart';
import '../providers.dart';
import 'gcode_layer_visualizer.dart';

part 'gcode_preview_card.g.dart';

/// The kinematics whose bed is no rectangle with its origin in a corner, which is all the preview draws.
const _unsupportedKinematics = {'delta', 'rotary_delta', 'polar', 'winch'};

/// The file that is printed right now, null if nothing is printed (or the app may not show its preview).
@riverpod
Future<GCodeFile?> _printedFile(Ref ref, String machineUUID) async {
  if (!ref.watch(canUseProFeaturesProvider(machineUUID))) return null;

  final printing = await ref.watch(
    printerProvider(machineUUID).selectAsync(
      (printer) => const {PrintState.printing, PrintState.paused}.contains(printer.print.state),
    ),
  );
  if (!printing) return null;

  return ref.watch(printerProvider(machineUUID).selectAsync((printer) => printer.currentFile));
}

/// Shows the layer that is printed right now, while something is printed. It follows the print, or shows the layer
/// picked with its slider.
///
/// The G-code file is only downloaded once the user asks for it: it can be large, and the dashboard is also opened
/// over slow or metered connections.
class GCodePreviewCard extends ConsumerWidget {
  const GCodePreviewCard({super.key, required this.machineUUID});

  static Widget preview() => const _Preview();

  final String machineUUID;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncGuard(
      animate: true,
      debugLabel: 'GCodePreviewCard-$machineUUID',
      toGuard: _printedFileProvider(machineUUID).selectAs((file) => file != null),
      childOnData: _PrintedFileCard(machineUUID: machineUUID),
    );
  }
}

class _PrintedFileCard extends HookConsumerWidget {
  const _PrintedFileCard({required this.machineUUID});

  final String machineUUID;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = ref.watch(_printedFileProvider(machineUUID)).value;
    final config = ref.watch(printerProvider(machineUUID).select((printer) => printer.value?.configFile));
    // Another file is another download to ask for
    final requestedFor = useState<GCodeFile?>(null);
    if (file == null || config == null) return const SizedBox.shrink();

    final themeData = Theme.of(context);
    final numberFormat = NumberFormat.decimalPattern(context.locale.toStringWithSeparator())..maximumFractionDigits = 1;

    void openPage() => context.pushNamed(
      ProRoutes.fileManager_exlorer_gcodePreview.name,
      pathParameters: {'path': file.parentPath},
      queryParameters: {'machineUUID': machineUUID, 'live': 'true'},
      extra: file,
    );

    final Widget body;
    if (_unsupportedKinematics.contains(config.configPrinter?.kinematics)) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          'pages.dashboard.control.gcode_preview_card.kinematic_not_supported',
          textAlign: TextAlign.center,
          style: themeData.textTheme.bodySmall,
        ).tr(),
      );
    } else if (requestedFor.value != file) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Center(
          child: FilledButton.tonalIcon(
            onPressed: () => requestedFor.value = file,
            icon: const Icon(Icons.download_outlined),
            label: Text(
              '${tr('pages.dashboard.control.gcode_preview_card.load')} (${numberFormat.formatFileSize(file.size)})',
            ),
          ),
        ),
      );
    } else {
      body = _LoadedPreview(machineUUID: machineUUID, file: file, config: config);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('pages.dashboard.control.gcode_preview_card.title').tr(),
              subtitle: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                icon: const Icon(Icons.open_in_full),
                onPressed: openPage,
              ),
            ),
            body,
          ],
        ),
      ),
    );
  }
}

/// Downloads and parses the [file], then shows its layers.
class _LoadedPreview extends ConsumerWidget {
  const _LoadedPreview({required this.machineUUID, required this.file, required this.config});

  final String machineUUID;
  final GCodeFile file;
  final ConfigFile config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final structure = ref.watch(gcodeStructureProvider(machineUUID, file));
    final themeData = Theme.of(context);

    return switch (structure) {
      AsyncData(:final value) => _Layers(machineUUID: machineUUID, config: config, structure: value),
      AsyncError(:final error) => Padding(
        padding: const EdgeInsets.all(16),
        child: SimpleErrorWidget(
          title: const Text('components.gcode_preview.parsing.error.title').tr(),
          body: Text('$error', maxLines: 4, overflow: TextOverflow.ellipsis),
          action: TextButton(
            onPressed: () => ref.invalidate(gcodeStructureProvider(machineUUID, file)),
            child: const Text('general.retry').tr(),
          ),
        ),
      ),
      AsyncLoading(:final progress) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              // The first half of the progress is the download, the second half the parsing
              (progress ?? 0) < 0.5
                  ? 'components.gcode_preview.downloading.progress'
                  : 'components.gcode_preview.parsing.progress',
              style: themeData.textTheme.bodySmall,
            ).tr(args: [context.percentNumFormat().format(((progress ?? 0) % 0.5) * 2)]),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress == null ? null : (progress % 0.5) * 2),
          ],
        ),
      ),
    };
  }
}

class _Layers extends HookConsumerWidget {
  const _Layers({required this.machineUUID, required this.config, required this.structure});

  final String machineUUID;
  final ConfigFile config;
  final GCodeStructure structure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final renderer = useMemoized(() => GCodeLayerRenderer(structure), [structure]);
    final follow = useState(true);
    final pickedLayer = useState(0);

    // Only listened to while the print is followed: it changes several times a second
    final filePosition = follow.value
        ? ref.watch(printerProvider(machineUUID).select((printer) => printer.value?.virtualSdCard?.filePosition ?? 0))
        : 0;

    final layer = useMemoized(
      () => follow.value
          ? renderer.createRenderDataForFilePosition(filePosition)
          : renderer.createRenderDataForLayer(layerIndex: pickedLayer.value),
      [renderer, follow.value, filePosition, pickedLayer.value],
    );
    final themeData = Theme.of(context);
    final numberFormat = context.numFormat();
    final maxLayer = structure.maxLayer;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: GCodeLayerVisualizer(printerConfig: config, currentLayer: layer),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${tr('components.gcode_preview.layer.one')}: '
                  '${numberFormat.format(maxLayer == 0 ? 0 : layer.metaData.layer + 1)}/${numberFormat.format(maxLayer)}',
                  style: themeData.textTheme.bodyMedium,
                ),
              ),
              Text('pages.dashboard.control.gcode_preview_card.follow', style: themeData.textTheme.bodySmall).tr(),
              const SizedBox(width: 4),
              Switch(
                value: follow.value,
                onChanged: (value) {
                  // Browsing starts at the layer that is printed
                  pickedLayer.value = layer.metaData.layer;
                  follow.value = value;
                },
              ),
            ],
          ),
        ),
        if (!follow.value && maxLayer > 1)
          Slider(
            value: pickedLayer.value.clamp(0, maxLayer - 1).toDouble(),
            max: (maxLayer - 1).toDouble(),
            divisions: maxLayer - 1,
            onChanged: (value) => pickedLayer.value = value.round(),
          ),
      ],
    );
  }
}

/// The card for the editor of the dashboard: a small made up print.
class _Preview extends HookWidget {
  const _Preview();

  /// Squares that get smaller, with a travel to each of them
  static GCodeStructure _sample() {
    final gcode = StringBuffer('G1 Z0.2\n');
    var extruded = 0;
    for (var inset = 20.0; inset < 90; inset += 12) {
      final far = 200 - inset;
      gcode
        ..writeln('G1 X$inset Y$inset')
        ..writeln('G1 X$far Y$inset E${++extruded}')
        ..writeln('G1 X$far Y$far E${++extruded}')
        ..writeln('G1 X$inset Y$far E${++extruded}')
        ..writeln('G1 X$inset Y$inset E${++extruded}')
        ..writeln('G1 E${extruded - 1}');
    }
    return (GCodeParser()..add(utf8.encode(gcode.toString()))).finish();
  }

  @override
  Widget build(BuildContext context) {
    final layer = useMemoized(() {
      final structure = _sample();
      return GCodeLayerRenderer(structure).createRenderDataForLayer(layerIndex: 0, stopAtMove: structure.moves.length - 6);
    });

    return Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('pages.dashboard.control.gcode_preview_card.title').tr(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: GCodeLayerView(bedWidth: 200, bedHeight: 200, layer: layer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
