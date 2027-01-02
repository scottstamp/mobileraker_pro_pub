/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:typed_data';
import 'dart:ui';

import 'data/model/gcode_moves.dart';
import 'data/model/gcode_structure.dart';
import 'data/model/layer_render_data.dart';

/// Turns the layers of a parsed G-code file into what is drawn for them.
class GCodeLayerRenderer {
  const GCodeLayerRenderer(this.source);

  final GCodeStructure source;

  /// The layer the printer is in once it has read the file up to [filePos], with the moves it read so far.
  LayerRenderData createRenderDataForFilePosition(int filePos) {
    final layers = source.layers;
    if (layers.isEmpty) return createRenderDataForLayer(layerIndex: 0);

    // The moves before the position are done, the layer is the one of the last of them
    final done = source.moves.movesBefore(filePos);
    final layerIndex = done == 0 ? 0 : source.layerOfMove(done - 1);
    return createRenderDataForLayer(layerIndex: layerIndex, stopAtMove: done);
  }

  /// The layer with the [layerIndex] (clamped to the layers there are).
  ///
  /// All of it, or only the moves before [stopAtMove] (an index into all moves of the file), or the ones the printer
  /// has read at [stopAtFilePos]. With [lastNext] it comes with the layers below and above it.
  LayerRenderData createRenderDataForLayer({
    required int layerIndex,
    int? stopAtMove,
    int? stopAtFilePos,
    bool lastNext = true,
  }) {
    final layers = source.layers;
    final moves = source.moves;
    if (layers.isEmpty) {
      return LayerRenderData(
        metaData: (layer: 0, maxLayer: 0, moveStart: 0, moveEnd: 0, currentMove: 0, filePosStart: 0, filePosEnd: 0),
      );
    }

    final index = layerIndex.clamp(0, layers.length - 1);
    final layer = layers[index];
    final moveStart = layer.move;
    final moveEnd = source.moveEndOf(index);
    final currentMove =
        (stopAtMove ?? (stopAtFilePos == null ? moveEnd : moves.movesBefore(stopAtFilePos, start: moveStart, end: moveEnd)))
            .clamp(moveStart, moveEnd);

    final extrusion = Path();
    final travel = Path();
    final retractions = BytesBuilder(copy: false);
    final unretractions = BytesBuilder(copy: false);
    _draw(moves, moveStart, currentMove, extrusion: extrusion, travel: travel, points: (retractions, unretractions));

    return LayerRenderData(
      metaData: (
        layer: index,
        maxLayer: layers.length,
        moveStart: moveStart,
        moveEnd: moveEnd,
        currentMove: currentMove,
        filePosStart: layer.filePos,
        filePosEnd: index + 1 < layers.length ? layers[index + 1].filePos : _lastFilePosition(moves),
      ),
      z: layer.z,
      extrusion: extrusion,
      travel: travel,
      retractions: _floats(retractions),
      unretractions: _floats(unretractions),
      previousLayer: lastNext && index > 0 ? _extrusionOf(index - 1) : null,
      nextLayer: lastNext && index + 1 < layers.length ? _extrusionOf(index + 1) : null,
      toolhead: currentMove > moveStart ? Offset(moves.x[currentMove - 1], moves.y[currentMove - 1]) : null,
    );
  }

  Path _extrusionOf(int layerIndex) {
    final path = Path();
    _draw(source.moves, source.layers[layerIndex].move, source.moveEndOf(layerIndex), extrusion: path);
    return path;
  }

  /// Draws the moves from [start] up to [end]. A move starts where the one before it ended, the first move of a
  /// file has no start and is not drawn.
  static void _draw(
    GCodeMoves moves,
    int start,
    int end, {
    required Path extrusion,
    Path? travel,
    (BytesBuilder retractions, BytesBuilder unretractions)? points,
  }) {
    final x = moves.x;
    final y = moves.y;
    final types = moves.types;

    // Which path the pen is on, so that connected lines are one line
    var onExtrusion = false;
    var onTravel = false;
    for (var move = start; move < end; move++) {
      if (move == 0) continue;
      final type = types[move];
      if (type == GCodeMoveType.extrude.index) {
        if (!onExtrusion) extrusion.moveTo(x[move - 1], y[move - 1]);
        extrusion.lineTo(x[move], y[move]);
        onExtrusion = true;
        onTravel = false;
      } else if (type == GCodeMoveType.travel.index) {
        if (travel != null) {
          if (!onTravel) travel.moveTo(x[move - 1], y[move - 1]);
          travel.lineTo(x[move], y[move]);
        }
        onTravel = true;
        onExtrusion = false;
      } else if (points != null) {
        final target = type == GCodeMoveType.retract.index ? points.$1 : points.$2;
        target.add(Float32List.fromList([x[move], y[move]]).buffer.asUint8List());
      }
    }
  }

  static Float32List _floats(BytesBuilder bytes) {
    final data = bytes.takeBytes();
    return data.buffer.asFloat32List(data.offsetInBytes, data.lengthInBytes ~/ 4);
  }

  static int _lastFilePosition(GCodeMoves moves) => moves.length == 0 ? 0 : moves.filePositions[moves.length - 1];
}
