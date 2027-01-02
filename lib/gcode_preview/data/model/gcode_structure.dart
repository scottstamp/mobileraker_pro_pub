/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:freezed_annotation/freezed_annotation.dart';

import 'gcode_moves.dart';
import 'layer.dart';

part 'gcode_structure.freezed.dart';

/// A parsed G-code file: its moves and the layers they make up.
@freezed
sealed class GCodeStructure with _$GCodeStructure {
  const GCodeStructure._();

  const factory GCodeStructure({
    required List<Layer> layers,

    /// All moves of the file. A layer has the moves from its [Layer.move] up to the one of the next layer.
    required GCodeMoves moves,
  }) = _GCodeStructure;

  factory GCodeStructure.empty() => GCodeStructure(layers: const [], moves: GCodeMoves.empty());

  int get maxLayer => layers.length;

  /// The index of the first move after the layer with the [layerIndex].
  int moveEndOf(int layerIndex) => layerIndex + 1 < layers.length ? layers[layerIndex + 1].move : moves.length;

  /// The index of the layer that has the move.
  int layerOfMove(int move) {
    var low = 0;
    var high = layers.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (layers[mid].move <= move) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }
}
