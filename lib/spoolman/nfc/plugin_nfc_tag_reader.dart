/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/util/logger.dart';
import 'package:flutter/foundation.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:nfc_manager/nfc_manager_ios.dart';

import 'nfc_tag_reader.dart';
import 'spoolman_tag_content.dart';

/// Reads and writes NFC tags with the NFC hardware of the phone, through the `nfc_manager` plugin.
///
/// On Android the app reads tags itself while a session is open (reader mode), without any system UI. On iOS the
/// system shows its scanning sheet for the length of a session.
class PluginNfcTagReader implements NfcTagWriter {
  /// The read that waits for a tag
  Completer<NfcTag?>? _waiting;

  /// The tag of the last read. It can be used for as long as it stays at the phone.
  NfcTag? _present;

  @override
  Future<NfcState> state() async {
    try {
      return switch (await NfcManager.instance.checkAvailability()) {
        NfcAvailability.enabled => NfcState.available,
        NfcAvailability.disabled => NfcState.disabled,
        NfcAvailability.unsupported => NfcState.unsupported,
      };
    } catch (e) {
      // No NFC plugin on this platform
      return NfcState.unsupported;
    }
  }

  @override
  Future<ScannedTag?> read({required String iosAlertMessage}) async {
    final tag = await _waitForTag(iosAlertMessage);
    return tag == null ? null : _describe(tag);
  }

  @override
  Future<void> finish({String? iosAlertMessage, String? iosErrorMessage}) async {
    _present = null;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(null);
    try {
      await NfcManager.instance.stopSession(alertMessageIos: iosAlertMessage, errorMessageIos: iosErrorMessage);
    } catch (e) {
      talker.warning('[NFC] Could not end the session: $e');
    }
  }

  @override
  Future<bool> write(
    String uid,
    SpoolmanTagContent content, {
    required String iosAlertMessage,
    void Function()? onWaitingForTag,
  }) async {
    final message = content.toNdefMessage();

    final present = _present;
    if (present != null && _uidOf(present) == uid) {
      try {
        await _write(present, message);
        return true;
      } on NfcTagWriteException catch (e) {
        // Anything else than a tag that is gone will not get better by holding it to the phone again
        if (e.error != NfcTagWriteError.failed) rethrow;
      }
    }

    onWaitingForTag?.call();
    final tag = await _waitForTag(iosAlertMessage);
    if (tag == null) return false;
    if (_uidOf(tag) != uid) throw const NfcTagWriteException(NfcTagWriteError.otherTag);
    await _write(tag, message);
    return true;
  }

  /// Opens a session, replacing the one that is open, and answers with the first tag it sees. Null once [finish]
  /// ends it or iOS closes its sheet.
  Future<NfcTag?> _waitForTag(String iosAlertMessage) async {
    await finish();
    final waiting = _waiting = Completer<NfcTag?>();

    void complete(NfcTag? tag) {
      if (!waiting.isCompleted) waiting.complete(tag);
    }

    await NfcManager.instance.startSession(
      // The kinds of tags that carry a UID Spoolman can link: NFC-A/B (NTAG, MIFARE) and NFC-V (ICODE)
      pollingOptions: {NfcPollingOption.iso14443, NfcPollingOption.iso15693},
      alertMessageIos: iosAlertMessage,
      // The session has to outlive the read, a tag is written after it was identified
      invalidateAfterFirstReadIos: false,
      onDiscovered: complete,
      onSessionErrorIos: (_) => complete(null),
    );

    final tag = await waiting.future;
    if (identical(_waiting, waiting)) _waiting = null;
    _present = tag;
    return tag;
  }

  Future<ScannedTag> _describe(NfcTag tag) async {
    SpoolmanTagContent? content;
    try {
      content = SpoolmanTagContent.fromNdefMessage(await _readNdef(tag));
    } catch (e) {
      // The UID is what identifies the tag, its content is a bonus
      talker.info('[NFC] Could not read the content of the tag: $e');
    }
    return ScannedTag(_uidOf(tag) ?? '', _formatOf(tag), content);
  }

  Future<NdefMessage?> _readNdef(NfcTag tag) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final ndef = NdefAndroid.from(tag);
      return ndef?.cachedNdefMessage ?? await ndef?.getNdefMessage();
    }
    final ndef = NdefIos.from(tag);
    return ndef?.cachedNdefMessage ?? await ndef?.readNdef();
  }

  Future<void> _write(NfcTag tag, NdefMessage message) async {
    const unsupported = NfcTagWriteException(NfcTagWriteError.unsupported);
    const readOnly = NfcTagWriteException(NfcTagWriteError.readOnly);
    const tooSmall = NfcTagWriteException(NfcTagWriteError.tooSmall);

    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final ndef = NdefAndroid.from(tag);
        if (ndef != null) {
          if (!ndef.isWritable) throw readOnly;
          if (message.byteLength > ndef.maxSize) throw tooSmall;
          await ndef.writeNdefMessage(message);
          return;
        }
        // A blank tag that was never formatted for NDEF
        final formatable = NdefFormatableAndroid.from(tag);
        if (formatable == null) throw unsupported;
        await formatable.format(message);
        return;
      }

      final ndef = NdefIos.from(tag);
      if (ndef == null) throw unsupported;
      final status = await ndef.queryNdefStatus();
      switch (status.status) {
        case NdefStatusIos.notSupported:
          throw unsupported;
        case NdefStatusIos.readOnly:
          throw readOnly;
        case NdefStatusIos.readWrite:
          if (message.byteLength > status.capacity) throw tooSmall;
      }
      await ndef.writeNdef(message);
    } on NfcTagWriteException {
      rethrow;
    } catch (e) {
      // The plugin reports a tag that left the field (and anything else the hardware does) as platform error
      throw NfcTagWriteException(NfcTagWriteError.failed, e);
    }
  }

  /// The hardware UID of the tag as uppercase hex, null for a kind of tag that has none the plugin knows.
  static String? _uidOf(NfcTag tag) {
    final Uint8List? id;
    if (defaultTargetPlatform == TargetPlatform.android) {
      id = NfcTagAndroid.from(tag)?.id;
    } else {
      id =
          MiFareIos.from(tag)?.identifier ??
          Iso15693Ios.from(tag)?.identifier ??
          Iso7816Ios.from(tag)?.identifier ??
          FeliCaIos.from(tag)?.currentIDm;
    }
    if (id == null) return null;

    return [for (final byte in id) byte.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
  }

  /// The kind of tag for Spoolman, which only keeps it as a hint: `ntag` for the NTAG and MIFARE Ultralight family.
  static String? _formatOf(NfcTag tag) {
    final isUltralight = defaultTargetPlatform == TargetPlatform.android
        ? MifareUltralightAndroid.from(tag) != null
        : MiFareIos.from(tag)?.mifareFamily == MiFareFamilyIos.ultralight;
    return isUltralight ? 'ntag' : null;
  }
}
