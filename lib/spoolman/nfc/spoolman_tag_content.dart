/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nfc_manager/ndef_record.dart';

// What a message is made of, for the code that builds or reads one
export 'package:nfc_manager/ndef_record.dart' show NdefMessage, NdefRecord, TypeNameFormat;

/// What an NFC tag says about the spool it is stuck to: the IDs of the spool and its filament in Spoolman.
///
/// It is stored the way nfc2klipper (https://github.com/bofh69/nfc2klipper) stores it, so that readers at a printer
/// understand the tags written here and the other way round: one NDEF text record with the lines `SPOOL:<id>` and
/// `FILAMENT:<id>`. That is about 30 bytes, an NTAG213 holds 144.
@immutable
class SpoolmanTagContent {
  const SpoolmanTagContent({this.spoolId, this.filamentId})
    : assert(spoolId != null || filamentId != null, 'A tag is about a spool or a filament');

  final int? spoolId;
  final int? filamentId;

  static const _spool = 'SPOOL';
  static const _filament = 'FILAMENT';

  /// The record type of NDEF text records: `T`.
  static final Uint8List _textType = Uint8List.fromList(const [0x54]);

  /// The text of the record: `SPOOL:12\nFILAMENT:3\n`.
  String get text => [
    if (spoolId != null) '$_spool:$spoolId\n',
    if (filamentId != null) '$_filament:$filamentId\n',
  ].join();

  /// The NDEF message to write: a single text record.
  NdefMessage toNdefMessage() {
    final language = ascii.encode('en');
    return NdefMessage(
      records: [
        NdefRecord(
          typeNameFormat: TypeNameFormat.wellKnown,
          type: _textType,
          identifier: Uint8List(0),
          // A status byte with the length of the language code, the code, then the text as UTF-8
          payload: Uint8List.fromList([language.length, ...language, ...utf8.encode(text)]),
        ),
      ],
    );
  }

  /// What the text records of the [message] say, null if they say nothing about a spool or filament.
  static SpoolmanTagContent? fromNdefMessage(NdefMessage? message) =>
      parse([for (final record in message?.records ?? const <NdefRecord>[]) ?_textOf(record)]);

  /// What the [texts] say, null if they say nothing about a spool or filament. Later lines win.
  static SpoolmanTagContent? parse(Iterable<String> texts) {
    int? spoolId;
    int? filamentId;
    for (final text in texts) {
      for (final line in const LineSplitter().convert(text)) {
        final parts = line.split(':');
        if (parts.length != 2) continue;
        final id = int.tryParse(parts[1].trim());
        if (id == null) continue;
        switch (parts[0].trim()) {
          case _spool:
            spoolId = id;
          case _filament:
            filamentId = id;
        }
      }
    }
    if (spoolId == null && filamentId == null) return null;

    return SpoolmanTagContent(spoolId: spoolId, filamentId: filamentId);
  }

  /// The text of an NDEF text record, null for any other record.
  static String? _textOf(NdefRecord record) {
    final payload = record.payload;
    if (record.typeNameFormat != TypeNameFormat.wellKnown || !listEquals(record.type, _textType) || payload.isEmpty) {
      return null;
    }

    final status = payload.first;
    final start = 1 + (status & 0x3F);
    if (start > payload.length) return null;
    final bytes = payload.sublist(start);

    // The highest bit of the status byte marks UTF-16
    if (status & 0x80 == 0) return utf8.decode(bytes, allowMalformed: true);
    return String.fromCharCodes([
      for (var i = 0; i + 1 < bytes.length; i += 2) bytes[i] << 8 | bytes[i + 1],
    ]).replaceFirst('\uFEFF', '');
  }

  @override
  bool operator ==(Object other) =>
      other is SpoolmanTagContent && other.spoolId == spoolId && other.filamentId == filamentId;

  @override
  int get hashCode => Object.hash(spoolId, filamentId);

  @override
  String toString() => 'SpoolmanTagContent(spool: $spoolId, filament: $filamentId)';
}
