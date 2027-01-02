/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'dart:math' as math;
import 'dart:ui';

import 'package:common/data/dto/config/config_file.dart';
import 'package:common/service/setting_service.dart';
import 'package:common/ui/components/print_bed_painter.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../data/model/gcode_visualizer_settings_key.dart';
import '../data/model/layer_render_data.dart';

/// Draws a layer of a G-code file on the bed of the printer, seen from above. What is drawn (grid, travels, the
/// layers below and above, ...) follows the [GCodeVisualizerSettingsKey] settings.
///
/// It is as wide as it can be and has the shape of the bed.
class GCodeLayerVisualizer extends StatelessWidget {
  const GCodeLayerVisualizer({super.key, required this.printerConfig, required this.currentLayer});

  final ConfigFile printerConfig;
  final LayerRenderData currentLayer;

  @override
  Widget build(BuildContext context) => GCodeLayerView(
    bedWidth: printerConfig.sizeX,
    bedHeight: printerConfig.sizeY,
    bedXOffset: printerConfig.minX,
    bedYOffset: printerConfig.minY,
    layer: currentLayer,
  );
}

/// [GCodeLayerVisualizer] for a bed that is given by its size (in mm) instead of by the config of a printer.
class GCodeLayerView extends ConsumerWidget {
  const GCodeLayerView({
    super.key,
    required this.bedWidth,
    required this.bedHeight,
    this.bedXOffset = 0,
    this.bedYOffset = 0,
    required this.layer,
  });

  final double bedWidth;
  final double bedHeight;

  /// The coordinate of the left edge of the bed
  final double bedXOffset;

  /// The coordinate of the front edge of the bed
  final double bedYOffset;
  final LayerRenderData layer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    bool enabled(GCodeVisualizerSettingsKey key) => ref.watch(boolSettingProvider(key, key.defaultValue! as bool));
    const widthKey = GCodeVisualizerSettingsKey.extrusionWidthMultiplier;
    final widthMultiplier = ref.watch(doubleSettingProvider(widthKey, widthKey.defaultValue! as double));

    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;
    // A bed without a size (a config that could not be read) still gets a square to draw on
    final width = bedWidth > 0 ? bedWidth : 200.0;
    final height = bedHeight > 0 ? bedHeight : 200.0;

    return AspectRatio(
      aspectRatio: width / height,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: GCodeLayerPainter(
            layer: layer,
            bedWidth: width,
            bedHeight: height,
            bedXOffset: bedXOffset,
            bedYOffset: bedYOffset,
            renderGrid: enabled(GCodeVisualizerSettingsKey.showGrid),
            renderAxis: enabled(GCodeVisualizerSettingsKey.showAxes),
            showPreviousLayer: enabled(GCodeVisualizerSettingsKey.showPreviousLayer),
            showNextLayer: enabled(GCodeVisualizerSettingsKey.showNextLayer),
            showExtrusion: enabled(GCodeVisualizerSettingsKey.showExtrusion),
            showTravel: enabled(GCodeVisualizerSettingsKey.showTravel),
            showRetraction: enabled(GCodeVisualizerSettingsKey.showRetraction),
            extrusionWidth: GCodeLayerPainter.nozzleDiameter * widthMultiplier.clamp(0.1, 10),
            backgroundColor: colorScheme.surface,
            logoColor: colorScheme.onSurface.withValues(alpha: 0.05),
            gridColor: themeData.disabledColor.withValues(alpha: 0.1),
            axisColor: themeData.disabledColor.withValues(alpha: 0.5),
            originColors: (x: Colors.red, y: Colors.blue),
            extrusionColor: colorScheme.primary,
            travelColor: colorScheme.tertiary.withValues(alpha: 0.6),
            retractionColor: colorScheme.error,
            unretractionColor: Colors.green,
            previousLayerColor: colorScheme.onSurface.withValues(alpha: 0.2),
            nextLayerColor: colorScheme.secondary.withValues(alpha: 0.3),
            toolheadColor: colorScheme.error,
          ),
        ),
      ),
    );
  }
}

class GCodeLayerPainter extends PrintBedPainter {
  const GCodeLayerPainter({
    required this.layer,
    required super.bedWidth,
    required super.bedHeight,
    required super.bedXOffset,
    required super.bedYOffset,
    required this.renderGrid,
    required this.renderAxis,
    required this.showPreviousLayer,
    required this.showNextLayer,
    required this.showExtrusion,
    required this.showTravel,
    required this.showRetraction,
    required this.extrusionWidth,
    required super.backgroundColor,
    required super.logoColor,
    required super.gridColor,
    required super.axisColor,
    required super.originColors,
    required this.extrusionColor,
    required this.travelColor,
    required this.retractionColor,
    required this.unretractionColor,
    required this.previousLayerColor,
    required this.nextLayerColor,
    required this.toolheadColor,
  });

  /// The width of a printed line before the multiplier of the settings, in mm. The file does not tell the nozzle.
  static const nozzleDiameter = 0.4;

  final LayerRenderData layer;

  @override
  bool get renderLogo => false;
  @override
  final bool renderGrid;
  @override
  final bool renderAxis;
  final bool showPreviousLayer;
  final bool showNextLayer;
  final bool showExtrusion;
  final bool showTravel;
  final bool showRetraction;

  /// The width of a printed line in mm
  final double extrusionWidth;
  final Color extrusionColor;
  final Color travelColor;
  final Color retractionColor;
  final Color unretractionColor;
  final Color previousLayerColor;
  final Color nextLayerColor;
  final Color toolheadColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Draws the bed and leaves the canvas in the coordinates of the bed: mm, with Y pointing up
    super.paint(canvas, size);

    // One pixel in mm: nothing is drawn thinner, or a whole bed on a phone would be all but invisible
    final pixel = bedWidth / math.max(size.width, 1);
    Paint line(Color color, double width) => strokePaint(color, math.max(width, pixel))
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final previousLayer = layer.previousLayer;
    if (showPreviousLayer && previousLayer != null) {
      canvas.drawPath(previousLayer, line(previousLayerColor, extrusionWidth));
    }
    final nextLayer = layer.nextLayer;
    if (showNextLayer && nextLayer != null) canvas.drawPath(nextLayer, line(nextLayerColor, extrusionWidth));
    if (showTravel) canvas.drawPath(layer.travel, line(travelColor, 0));
    if (showExtrusion) canvas.drawPath(layer.extrusion, line(extrusionColor, extrusionWidth));
    if (showRetraction) {
      final radius = math.max(extrusionWidth * 0.75, pixel * 1.5);
      Paint dots(Color color) => Paint()
        ..color = color
        ..strokeWidth = radius * 2
        ..strokeCap = StrokeCap.round;
      canvas.drawRawPoints(PointMode.points, layer.retractions, dots(retractionColor));
      canvas.drawRawPoints(PointMode.points, layer.unretractions, dots(unretractionColor));
    }

    final toolhead = layer.toolhead;
    if (toolhead != null) {
      final radius = math.max(extrusionWidth * 2, pixel * 4);
      canvas.drawCircle(toolhead, radius, filledPaint(toolheadColor.withValues(alpha: 0.35)));
      canvas.drawCircle(toolhead, radius, strokePaint(toolheadColor, pixel * 1.5));
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(GCodeLayerPainter oldDelegate) =>
      !identical(oldDelegate.layer, layer) ||
      oldDelegate.bedWidth != bedWidth ||
      oldDelegate.bedHeight != bedHeight ||
      oldDelegate.bedXOffset != bedXOffset ||
      oldDelegate.bedYOffset != bedYOffset ||
      oldDelegate.renderGrid != renderGrid ||
      oldDelegate.renderAxis != renderAxis ||
      oldDelegate.showPreviousLayer != showPreviousLayer ||
      oldDelegate.showNextLayer != showNextLayer ||
      oldDelegate.showExtrusion != showExtrusion ||
      oldDelegate.showTravel != showTravel ||
      oldDelegate.showRetraction != showRetraction ||
      oldDelegate.extrusionWidth != extrusionWidth ||
      oldDelegate.extrusionColor != extrusionColor ||
      oldDelegate.backgroundColor != backgroundColor;
}
