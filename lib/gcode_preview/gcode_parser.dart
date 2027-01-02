/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'data/model/gcode_moves.dart';
import 'data/model/gcode_structure.dart';
import 'data/model/layer.dart';

/// Reads the G-code file at [path] into its moves and layers, off the UI thread. [onProgress] gets how much of the
/// file was read, from 0 to 1.
Future<GCodeStructure> parseGCodeFile(String path, {void Function(double progress)? onProgress}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_parseFileInIsolate, (path, port.sendPort), errorsAreFatal: true);
  final done = Completer<GCodeStructure>();

  final subscription = port.listen((message) {
    switch (message) {
      case final double progress:
        onProgress?.call(progress);
      case final GCodeStructure structure:
        done.complete(structure);
      case [final String error, final String stack]:
        done.completeError(FormatException('Could not read the G-code: $error'), StackTrace.fromString(stack));
      // The isolate ended without an answer
      case null:
        if (!done.isCompleted) done.completeError(const FormatException('Reading the G-code was stopped'));
    }
  });
  isolate.addOnExitListener(port.sendPort);

  try {
    return await done.future;
  } finally {
    await subscription.cancel();
    port.close();
  }
}

Future<void> _parseFileInIsolate((String path, SendPort port) args) async {
  final (path, port) = args;
  try {
    final file = File(path);
    final total = math.max(await file.length(), 1);
    final parser = GCodeParser();
    var reported = 0.0;
    await for (final chunk in file.openRead()) {
      parser.add(chunk);
      final progress = parser.bytesRead / total;
      if (progress - reported >= 0.01) {
        reported = progress;
        port.send(progress);
      }
    }
    // Hands the result over without copying it
    Isolate.exit(port, parser.finish());
  } catch (e, s) {
    Isolate.exit(port, ['$e', '$s']);
  }
}

/// Reads G-code into moves and layers. Feed it the bytes of a file in order with [add], then take the result with
/// [finish].
///
/// It follows what slicers write for FDM printers: linear moves (G0, G1), arcs around a center (G2, G3 with I and J),
/// absolute and relative positioning (G90, G91, M82, M83), positions that are set (G92), homing (G28) and firmware
/// retraction (G10, G11). Everything else, macros included, moves nothing as far as the parser can tell.
///
/// Layers are taken from the comments slicers write at a layer change. A file without them is cut into layers where
/// an extrusion starts at a new height.
class GCodeParser {
  static const _newline = 0x0A;
  static const _semicolon = 0x3B;
  static const _space = 0x20;

  /// Extrusions that start this much higher are a new layer, in mm. Keeps a vase from being a layer per move.
  static const _minLayerHeight = 0.04;

  /// The longest piece of an arc, in mm
  static const _arcSegmentLength = 1.0;

  // What slicers write where a layer starts: PrusaSlicer, SuperSlicer and OrcaSlicer, Cura and ideaMaker,
  // Bambu Studio, Simplify3D
  static final _layerMarkers = [
    ';LAYER_CHANGE',
    ';LAYER:',
    '; CHANGE_LAYER',
    '; layer ',
  ].map((marker) => Uint8List.fromList(marker.codeUnits)).toList();

  final _x = _FloatBuffer();
  final _y = _FloatBuffer();
  final _types = BytesBuilder(copy: false);
  final _filePositions = _UintBuffer();
  final List<Layer> _layers = [];

  /// The end of a line that came without its line break yet
  final BytesBuilder _pending = BytesBuilder(copy: false);
  int _pendingStart = 0;

  int _bytesRead = 0;

  /// How many bytes of the file were read
  int get bytesRead => _bytesRead;

  // Where the toolhead is. Nobody knows until the file says so: the first move only tells where it starts.
  bool _hasPosition = false;
  double _posX = 0;
  double _posY = 0;
  double _posZ = 0;
  double _posE = 0;
  bool _absolute = true;
  bool _absoluteExtrusion = true;

  // Layers
  bool _hasMarkers = false;
  bool _layerPending = false;

  /// The height the current layer is printed at, known once [_layerHasExtrusion]
  double _layerZ = 0;
  bool _layerHasExtrusion = false;

  void add(List<int> chunk) {
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    var lineStart = 0;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != _newline) continue;
      if (_pending.isEmpty) {
        _line(bytes, lineStart, i, _bytesRead + lineStart);
      } else {
        _pending.add(Uint8List.sublistView(bytes, lineStart, i));
        final line = _pending.takeBytes();
        _line(line, 0, line.length, _pendingStart);
      }
      lineStart = i + 1;
    }
    if (lineStart < bytes.length) {
      if (_pending.isEmpty) _pendingStart = _bytesRead + lineStart;
      // The chunk is reused by whoever reads the file
      _pending.add(Uint8List.fromList(Uint8List.sublistView(bytes, lineStart)));
    }
    _bytesRead += bytes.length;
  }

  GCodeStructure finish() {
    if (_pending.isNotEmpty) {
      final line = _pending.takeBytes();
      _line(line, 0, line.length, _pendingStart);
    }

    return GCodeStructure(
      layers: List.unmodifiable(_layers),
      moves: GCodeMoves(
        x: _x.take(),
        y: _y.take(),
        types: _types.takeBytes(),
        filePositions: _filePositions.take(),
      ),
    );
  }

  void _line(Uint8List bytes, int start, int end, int filePosition) {
    while (start < end && bytes[start] <= _space) {
      start++;
    }
    if (start >= end) return;

    if (bytes[start] == _semicolon) {
      if (_layerMarkers.any((marker) => _startsWith(bytes, start, end, marker))) _layerMarker();
      return;
    }

    // Only G and M commands move the toolhead. Lower case is as valid as upper case.
    final letter = bytes[start] & 0xDF;
    if (letter != 0x47 && letter != 0x4D) return;
    var cursor = start + 1;
    var number = 0;
    final digits = cursor;
    while (cursor < end && bytes[cursor] >= 0x30 && bytes[cursor] <= 0x39) {
      number = number * 10 + bytes[cursor] - 0x30;
      cursor++;
    }
    // No number (a macro that starts with G or M), or a command with a sub code like G38.2
    if (cursor == digits || (cursor < end && bytes[cursor] == 0x2E)) return;

    if (letter == 0x47) {
      switch (number) {
        case 0 || 1:
          _move(bytes, cursor, end, filePosition, arc: 0);
        case 2:
          _move(bytes, cursor, end, filePosition, arc: -1);
        case 3:
          _move(bytes, cursor, end, filePosition, arc: 1);
        case 10:
          _record(_posX, _posY, GCodeMoveType.retract, filePosition);
        case 11:
          _record(_posX, _posY, GCodeMoveType.unretract, filePosition);
        case 28:
          _home(bytes, cursor, end);
        // Klipper keeps the mode of the extruder apart from the one of the axes
        case 90:
          _absolute = true;
        case 91:
          _absolute = false;
        case 92:
          _setPosition(bytes, cursor, end);
      }
    } else if (number == 82) {
      _absoluteExtrusion = true;
    } else if (number == 83) {
      _absoluteExtrusion = false;
    }
  }

  void _layerMarker() {
    if (!_hasMarkers) {
      // The slicer says where layers start: what came before its first layer (a purge line) is part of that one
      _hasMarkers = true;
      _layers.clear();
      if (_x.length > 0) _layers.add(Layer(z: _posZ, move: 0, filePos: _filePositions[0]));
      _layerPending = _x.length == 0;
      // Its height is the one of its first extrusion from here on, not the one of the purge line
      _layerHasExtrusion = false;
      return;
    }
    _layerPending = true;
  }

  // The values of the parameters of the current command. NaN for a parameter that is not given.
  final Float64List _params = Float64List(26);

  void _readParams(Uint8List bytes, int cursor, int end) {
    _params.fillRange(0, 26, double.nan);
    while (cursor < end) {
      final char = bytes[cursor];
      if (char == _semicolon) return;
      final letter = char & 0xDF;
      if (letter < 0x41 || letter > 0x5A) {
        cursor++;
        continue;
      }
      cursor++;
      // A number: sign, digits and one dot
      var negative = false;
      if (cursor < end && (bytes[cursor] == 0x2D || bytes[cursor] == 0x2B)) {
        negative = bytes[cursor] == 0x2D;
        cursor++;
      }
      var value = 0.0;
      var scale = 0.0;
      var hasDigits = false;
      while (cursor < end) {
        final digit = bytes[cursor];
        if (digit >= 0x30 && digit <= 0x39) {
          hasDigits = true;
          if (scale == 0) {
            value = value * 10 + (digit - 0x30);
          } else {
            value += (digit - 0x30) * scale;
            scale /= 10;
          }
        } else if (digit == 0x2E && scale == 0) {
          scale = 0.1;
        } else {
          break;
        }
        cursor++;
      }
      // A letter without a number (G28 X) counts as given, with 0
      _params[letter - 0x41] = hasDigits ? (negative ? -value : value) : 0;
    }
  }

  double _param(int letter) => _params[letter - 0x41];

  void _move(Uint8List bytes, int cursor, int end, int filePosition, {required int arc}) {
    _readParams(bytes, cursor, end);
    final x = _param(0x58);
    final y = _param(0x59);
    final z = _param(0x5A);
    final e = _param(0x45);

    final targetX = x.isNaN ? _posX : (_absolute ? x : _posX + x);
    final targetY = y.isNaN ? _posY : (_absolute ? y : _posY + y);
    if (!z.isNaN) _posZ = _absolute ? z : _posZ + z;

    var extruded = 0.0;
    if (!e.isNaN) {
      extruded = _absoluteExtrusion ? e - _posE : e;
      _posE = _absoluteExtrusion ? e : _posE + e;
    }

    final positions = !x.isNaN || !y.isNaN;
    if (targetX == _posX && targetY == _posY && arc == 0 && (_hasPosition || !positions)) {
      // Filament moves while the toolhead stands still
      if (extruded < 0) _record(_posX, _posY, GCodeMoveType.retract, filePosition);
      if (extruded > 0) _record(_posX, _posY, GCodeMoveType.unretract, filePosition);
      return;
    }

    final type = extruded > 0 ? GCodeMoveType.extrude : GCodeMoveType.travel;
    // Without the comments of a slicer: printing goes on at a new height. A hop of the nozzle does not count, as
    // nothing is extruded up there.
    if (type == GCodeMoveType.extrude && !_hasMarkers && _layerHasExtrusion && _posZ - _layerZ >= _minLayerHeight) {
      _layerPending = true;
    }

    if (arc != 0) _arc(targetX, targetY, clockwise: arc < 0, type: type, filePosition: filePosition);
    _record(targetX, targetY, type, filePosition);
    _posX = targetX;
    _posY = targetY;
    _hasPosition = true;
  }

  /// Adds the points on the way of an arc from the position of the toolhead to the target, around the center that
  /// I and J give relative to the start. The target itself is added by the caller.
  void _arc(double targetX, double targetY, {required bool clockwise, required GCodeMoveType type, required int filePosition}) {
    final i = _param(0x49);
    final j = _param(0x4A);
    // Without a center (the R form) it is drawn as a straight line
    if (i.isNaN && j.isNaN) return;

    final centerX = _posX + (i.isNaN ? 0 : i);
    final centerY = _posY + (j.isNaN ? 0 : j);
    final radius = math.sqrt(math.pow(_posX - centerX, 2) + math.pow(_posY - centerY, 2));
    if (radius <= 0) return;

    final startAngle = math.atan2(_posY - centerY, _posX - centerX);
    var sweep = math.atan2(targetY - centerY, targetX - centerX) - startAngle;
    // The same start and target is a full circle
    if (clockwise && sweep >= 0) sweep -= 2 * math.pi;
    if (!clockwise && sweep <= 0) sweep += 2 * math.pi;

    final segments = (sweep.abs() * radius / _arcSegmentLength).ceil().clamp(1, 360);
    for (var step = 1; step < segments; step++) {
      final angle = startAngle + sweep * step / segments;
      _record(centerX + radius * math.cos(angle), centerY + radius * math.sin(angle), type, filePosition);
    }
  }

  void _home(Uint8List bytes, int cursor, int end) {
    _readParams(bytes, cursor, end);
    final all = _param(0x58).isNaN && _param(0x59).isNaN && _param(0x5A).isNaN;
    if (all || !_param(0x58).isNaN) _posX = 0;
    if (all || !_param(0x59).isNaN) _posY = 0;
    if (all || !_param(0x5A).isNaN) _posZ = 0;
  }

  void _setPosition(Uint8List bytes, int cursor, int end) {
    _readParams(bytes, cursor, end);
    if (!_param(0x58).isNaN) _posX = _param(0x58);
    if (!_param(0x59).isNaN) _posY = _param(0x59);
    if (!_param(0x5A).isNaN) _posZ = _param(0x5A);
    if (!_param(0x45).isNaN) _posE = _param(0x45);
  }

  void _record(double x, double y, GCodeMoveType type, int filePosition) {
    if (_layerPending || _layers.isEmpty) {
      _layerPending = false;
      _layerHasExtrusion = false;
      _layers.add(Layer(z: _posZ, move: _x.length, filePos: filePosition));
    }
    if (type == GCodeMoveType.extrude && !_layerHasExtrusion) {
      // The height of a layer is the one it is printed at, not the one the toolhead came from
      _layerHasExtrusion = true;
      _layerZ = _posZ;
      if (_layers.last.z != _posZ) _layers[_layers.length - 1] = _layers.last.copyWith(z: _posZ);
    }
    _x.add(x);
    _y.add(y);
    _types.addByte(type.index);
    _filePositions.add(filePosition);
  }

  static bool _startsWith(Uint8List bytes, int start, int end, Uint8List prefix) {
    if (end - start < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[start + i] != prefix[i]) return false;
    }
    return true;
  }
}

/// A list of floats that grows.
class _FloatBuffer {
  Float32List _data = Float32List(1 << 12);
  int length = 0;

  void add(double value) {
    if (length == _data.length) _data = Float32List(_data.length * 2)..setRange(0, length, _data);
    _data[length++] = value;
  }

  Float32List take() => Float32List.sublistView(_data, 0, length);
}

/// A list of unsigned integers that grows.
class _UintBuffer {
  Uint32List _data = Uint32List(1 << 12);
  int length = 0;

  int operator [](int index) => _data[index];

  void add(int value) {
    if (length == _data.length) _data = Uint32List(_data.length * 2)..setRange(0, length, _data);
    _data[length++] = value;
  }

  Uint32List take() => Uint32List.sublistView(_data, 0, length);
}
