/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:typed_data';

/// What the toolhead does in a move.
enum GCodeMoveType {
  /// Moves without extruding
  travel,

  /// Moves and extrudes
  extrude,

  /// Pulls filament back, without moving
  retract,

  /// Pushes filament forward again, without moving
  unretract,
}

/// The moves of a G-code file, in the order of the file.
///
/// A move is where the toolhead ends up (X and Y, in mm), what it did on the way there and where in the file the
/// command is. It starts where the move before it ended. Files have millions of moves, so they are kept in flat
/// lists instead of as objects. Two instances are only equal if they are the same one.
class GCodeMoves {
  GCodeMoves({required this.x, required this.y, required this.types, required this.filePositions})
    : assert(x.length == y.length && y.length == types.length && types.length == filePositions.length);

  GCodeMoves.empty() : this(x: Float32List(0), y: Float32List(0), types: Uint8List(0), filePositions: Uint32List(0));

  final Float32List x;
  final Float32List y;

  /// The index of the [GCodeMoveType] of each move
  final Uint8List types;

  /// The byte offset of the line of each move in the file, ascending. Several moves share one if a command was
  /// split up, an arc for example.
  final Uint32List filePositions;

  int get length => x.length;

  GCodeMoveType typeOf(int move) => GCodeMoveType.values[types[move]];

  /// The number of moves whose command starts before the [filePosition]: what the printer has read so far.
  int movesBefore(int filePosition, {int start = 0, int? end}) {
    var low = start;
    var high = end ?? length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (filePositions[mid] < filePosition) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
