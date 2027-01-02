/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:typed_data';
import 'dart:ui';

typedef LayerRenderMetaData = ({
  int layer,
  int maxLayer,
  int moveStart,
  int moveEnd,
  int currentMove,
  int filePosStart,
  int filePosEnd,
});

/// A layer of a G-code file, ready to be drawn. All coordinates are in mm on the bed.
///
/// [metaData] says which part of the file it is: the moves of the layer are `moveStart` up to `moveEnd`, drawn are
/// the ones before `currentMove`.
class LayerRenderData {
  LayerRenderData({
    required this.metaData,
    this.z = 0,
    Path? extrusion,
    Path? travel,
    Float32List? retractions,
    Float32List? unretractions,
    this.previousLayer,
    this.nextLayer,
    this.toolhead,
  }) : extrusion = extrusion ?? Path(),
       travel = travel ?? Path(),
       retractions = retractions ?? Float32List(0),
       unretractions = unretractions ?? Float32List(0);

  final LayerRenderMetaData metaData;

  /// The height of the layer
  final double z;

  /// The lines that were printed
  final Path extrusion;

  /// The ways of the toolhead without printing
  final Path travel;

  /// Where filament was pulled back: x and y, one pair per retraction
  final Float32List retractions;

  /// Where filament was pushed forward again: x and y, one pair each
  final Float32List unretractions;

  /// What was printed in the layer below, null if it was not asked for or there is none
  final Path? previousLayer;

  /// What is printed in the layer above, null if it was not asked for or there is none
  final Path? nextLayer;

  /// Where the toolhead is after the last drawn move, null if nothing of the layer was drawn
  final Offset? toolhead;
}
