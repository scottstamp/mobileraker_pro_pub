/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../dto/spoolman_tag.dart';
import 'plugin_nfc_tag_reader.dart';
import 'spoolman_tag_content.dart';

part 'nfc_tag_reader.g.dart';

/// What the phone can do with NFC tags right now.
enum NfcState {
  /// Tags can be read
  available,

  /// The phone has NFC, but it is turned off
  disabled,

  /// The phone has no NFC, or the app can not use it
  unsupported,
}

/// An NFC tag as it was read: its hardware UID, the kind of tag if the reader could tell (e.g. `ntag`), and what is
/// written on it about a spool or filament, if anything.
class ScannedTag {
  ScannedTag(String uid, [this.format, this.content]) : uid = SpoolmanTag.normalizeUid(uid);

  /// The UID the way Spoolman spells it: uppercase hex without separators
  final String uid;
  final String? format;
  final SpoolmanTagContent? content;

  /// The [uid] as colon separated bytes, the way tag readers show it
  String get displayUid => SpoolmanTag.formatUid(uid);

  @override
  bool operator ==(Object other) =>
      other is ScannedTag && other.uid == uid && other.format == format && other.content == content;

  @override
  int get hashCode => Object.hash(uid, format, content);

  @override
  String toString() => 'ScannedTag($displayUid, $format, $content)';
}

/// Reads NFC tags with the phone, to find the spool or filament a tag belongs to.
abstract interface class NfcTagReader {
  Future<NfcState> state();

  /// Waits for a tag to be held to the phone. Null if none was read, e.g. because the user cancelled.
  ///
  /// iOS shows its own sheet with the [iosAlertMessage] while it waits. It stays open until [finish].
  Future<ScannedTag?> read({required String iosAlertMessage});

  /// Ends the session of [read]: a read that still waits answers with null. iOS closes its sheet with one of the
  /// messages, the error one marks a failure.
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage});
}

/// Why a tag was not written.
enum NfcTagWriteError {
  /// The tag is write protected
  readOnly,

  /// The tag is of a kind that stores no NDEF data
  unsupported,

  /// The tag has less room than the content needs
  tooSmall,

  /// Another tag than the expected one was held to the phone
  otherTag,

  /// Writing started but did not finish, usually because the tag was moved away
  failed,
}

class NfcTagWriteException implements Exception {
  const NfcTagWriteException(this.error, [this.cause]);

  final NfcTagWriteError error;
  final Object? cause;

  @override
  String toString() => 'NfcTagWriteException(${error.name}${cause == null ? '' : ', $cause'})';
}

/// An [NfcTagReader] that also writes what a tag says about its spool or filament. Tags are never locked.
abstract interface class NfcTagWriter implements NfcTagReader {
  /// Writes the [content] on the tag with the [uid], replacing what is on it.
  ///
  /// That is the tag [read] just answered with if it is still at the phone. Otherwise [onWaitingForTag] is called and
  /// this waits like [read] for the tag to be held to the phone again. False if it was not, e.g. because the user
  /// cancelled with [finish].
  ///
  /// Throws an [NfcTagWriteException] if the tag can not be written.
  Future<bool> write(
    String uid,
    SpoolmanTagContent content, {
    required String iosAlertMessage,
    void Function()? onWaitingForTag,
  });
}

/// The reader of the build: the NFC hardware of the phone.
@Riverpod(keepAlive: true)
NfcTagReader nfcTagReader(Ref ref) => PluginNfcTagReader();
