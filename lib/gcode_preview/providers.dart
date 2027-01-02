/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:io';

import 'package:common/data/dto/files/gcode_file.dart';
import 'package:common/data/model/file_operation.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/service/moonraker/file_service.dart';
import 'package:common/util/extensions/ref_extension.dart';
import 'package:common/util/logger.dart';
import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../public_stub.dart';
import 'data/model/gcode_structure.dart';
import 'gcode_parser.dart';

part 'providers.g.dart';

/// Parses a G-code file that is on the disk of the phone. Its own provider, so that tests can do without isolates.
@riverpod
Future<GCodeStructure> Function(String path, {void Function(double progress)? onProgress}) gcodeFileParser(Ref ref) =>
    parseGCodeFile;

/// The moves and layers of a G-code file of the machine.
///
/// The file is downloaded and parsed whenever this is built: while it loads, the progress is the download from 0 to
/// 0.5 and the parsing from 0.5 to 1. The result is kept for a while after its last listener is gone, so that the
/// dashboard and the preview page share it.
@Riverpod(retry: noRetry)
class GcodeStructure extends _$GcodeStructure {
  @override
  Future<GCodeStructure> build(String machineUUID, GCodeFile file) async {
    ref.keepAliveFor(const Duration(minutes: 3));
    final cancelToken = CancelToken();
    ref.onDispose(cancelToken.cancel);

    void progress(double value) {
      if (ref.mounted) state = AsyncLoading(progress: value.clamp(0, 1));
    }

    progress(0);
    final fileService = ref.watch(fileServiceProvider(machineUUID));
    final parser = ref.watch(gcodeFileParserProvider);

    File? local;
    // Always a fresh copy: a file that was sliced again keeps its name
    final download = fileService.downloadFile(
      filePath: file.absolutPath,
      expectedFileSize: file.size,
      overWriteLocal: true,
      cancelToken: cancelToken,
    );
    await for (final event in download) {
      switch (event) {
        case FileOperationProgress(progress: final downloaded):
          progress(downloaded / 2);
        case FileDownloadComplete(file: final downloaded):
          local = downloaded;
        case FileOperationCanceled():
          throw const MobilerakerException('The download of the G-code file was canceled');
        default:
      }
    }
    if (local == null) throw const MobilerakerException('The G-code file could not be downloaded');
    // Nobody is waiting for the result anymore
    if (!ref.mounted) throw const MobilerakerException('The G-code preview was closed');

    progress(0.5);
    try {
      final structure = await parser(local.path, onProgress: (parsed) => progress(0.5 + parsed / 2));
      talker.info(
        '[GCodePreview $machineUUID] Parsed ${file.name}: ${structure.moves.length} moves in ${structure.maxLayer} layers',
      );
      return structure;
    } finally {
      // The parsed moves are all that is needed from here on
      try {
        await local.delete();
      } catch (_) {}
    }
  }
}
