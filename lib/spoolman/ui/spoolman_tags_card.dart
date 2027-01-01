/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'dart:async';

import 'package:common/service/ui/dialog_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:common/util/logger.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/spoolman_dto_mixin.dart';
import '../dto/spoolman_tag.dart';
import '../nfc/nfc_tag_reader.dart';
import '../nfc/spoolman_tag_content.dart';
import '../service/spoolman_service.dart';
import 'spool_tile.dart';

/// The NFC tags linked to a spool or filament in Spoolman (v0.27.0+), with the ways to link another one and to take
/// one off. A tag is linked by its hardware UID, nothing has to be stored on it for Spoolman to find its spool.
///
/// Linking with a phone that can write tags also writes the IDs of the spool and its filament on the tag, see
/// [SpoolmanTagContent]. That is for the readers that go by what a tag says.
///
/// Shows nothing if Spoolman knows no tags yet, or if there is neither a tag nor a way to link one.
class SpoolmanTagsCard extends HookConsumerWidget {
  const SpoolmanTagsCard({super.key, required this.machineUUID, required this.entity});

  final String machineUUID;
  final SpoolmanIdentifiableDtoMixin entity;

  List<SpoolmanTag>? get _tags => switch (entity) {
    GetSpool(:final tags) => tags,
    GetFilament(:final tags) => tags,
    _ => null,
  };

  /// `spool` or `filament`, for the middle of a sentence.
  String get _entityName =>
      tr(entity is GetSpool ? 'pages.spoolman.spool.one' : 'pages.spoolman.filament.one').toLowerCase();

  /// Spoolman answers with the changed tags the next time the spool or filament is read.
  void _refresh(WidgetRef ref) => switch (entity) {
    GetSpool() => ref.invalidate(spoolProvider(machineUUID, entity.id)),
    _ => ref.invalidate(filamentProvider(machineUUID, entity.id)),
  };

  Future<void> _link(BuildContext context, WidgetRef ref) async {
    final snackBarService = ref.read(snackBarServiceProvider);
    final outcome = await showDialog<_LinkOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LinkTagDialog(machineUUID: machineUUID, entity: entity),
    );
    if (outcome == null) return;

    // Linking may have worked even if something after it did not
    if (context.mounted) _refresh(ref);
    snackBarService.show(switch (outcome) {
      _LinkOutcome(:final error?) => SnackBarConfig(
        type: SnackbarType.error,
        title: tr('pages.spoolman.tags.title'),
        message: tr('pages.spoolman.tags.error', args: ['$error']),
      ),
      _LinkOutcome(:final writeError?) => SnackBarConfig(
        type: SnackbarType.warning,
        title: tr('pages.spoolman.tags.linked'),
        message: tr(
          'pages.spoolman.tags.write_failed',
          args: [tr('pages.spoolman.tags.write_errors.${writeError.name}')],
        ),
      ),
      _LinkOutcome(written: true) => SnackBarConfig(title: tr('pages.spoolman.tags.written')),
      _ => SnackBarConfig(title: tr('pages.spoolman.tags.linked')),
    });
  }

  Future<void> _unlink(WidgetRef ref, SpoolmanTag tag) async {
    final snackBarService = ref.read(snackBarServiceProvider);
    final service = ref.read(spoolmanServiceProvider(machineUUID));
    final confirmed = await ref
        .read(dialogServiceProvider)
        .showConfirm(
          title: tr('pages.spoolman.tags.unlink_confirm.title'),
          body: tr('pages.spoolman.tags.unlink_confirm.body', args: [tag.displayUid, _entityName]),
          actionLabel: tr('pages.spoolman.tags.unlink'),
        );
    if (confirmed?.confirmed != true) return;

    try {
      await service.unlinkTag(entity, tag.uid);
      snackBarService.show(SnackBarConfig(title: tr('pages.spoolman.tags.unlinked')));
    } catch (e) {
      talker.warning('[Spoolman $machineUUID] Could not unlink the tag ${tag.uid}: $e');
      snackBarService.show(
        SnackBarConfig(
          type: SnackbarType.error,
          title: tr('pages.spoolman.tags.title'),
          message: tr('pages.spoolman.tags.error', args: ['$e']),
        ),
      );
    }
    if (ref.context.mounted) _refresh(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;

    final reader = ref.watch(nfcTagReaderProvider);
    final nfcState = useFuture(useMemoized(reader.state, [reader])).data;
    final canLink = nfcState != null && nfcState != NfcState.unsupported;

    final tags = _tags;
    if (tags == null || (tags.isEmpty && !canLink)) return const SizedBox.shrink();

    final dateFormat = DateFormat.yMMMd(context.locale.toStringWithSeparator());

    return Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.nfc),
              title: const Text('pages.spoolman.tags.title').tr(),
              trailing: canLink
                  ? TextButton(
                      onPressed: () => _link(context, ref),
                      child: const Text('pages.spoolman.tags.link').tr(),
                    )
                  : null,
            ),
            if (tags.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'pages.spoolman.tags.empty',
                  style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ).tr(),
              ),
            for (final tag in tags)
              ListTile(
                key: ValueKey(tag.uid),
                dense: true,
                title: Text(tag.displayUid, style: themeData.textTheme.bodyLarge),
                subtitle: Text(
                  [
                    tr('pages.spoolman.tags.added', args: [dateFormat.format(tag.added.toLocal())]),
                    ?tag.format,
                  ].join(' · '),
                ),
                trailing: IconButton(
                  tooltip: tr('pages.spoolman.tags.unlink'),
                  icon: const Icon(Icons.link_off),
                  onPressed: () => _unlink(ref, tag),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How linking a tag ended. Without an [error] the tag is linked.
class _LinkOutcome {
  const _LinkOutcome({this.written = false, this.writeError, this.error});

  /// The IDs of the spool or filament were written on the tag
  final bool written;

  /// Why they were not, although the phone can write tags
  final NfcTagWriteError? writeError;

  /// Why the tag could not be linked
  final Object? error;
}

enum _LinkStage { scanning, linking, writing, holdAgain }

/// Waits for a tag, links it to the [entity] in Spoolman and writes the IDs of the entity on it. Pops with a
/// [_LinkOutcome], or with nothing if it was cancelled before anything changed.
class _LinkTagDialog extends ConsumerStatefulWidget {
  const _LinkTagDialog({required this.machineUUID, required this.entity});

  final String machineUUID;
  final SpoolmanIdentifiableDtoMixin entity;

  @override
  ConsumerState<_LinkTagDialog> createState() => _LinkTagDialogState();
}

class _LinkTagDialogState extends ConsumerState<_LinkTagDialog> {
  late final NfcTagReader _reader = ref.read(nfcTagReaderProvider);
  late final SpoolmanService _service = ref.read(spoolmanServiceProvider(widget.machineUUID));

  _LinkStage _stage = _LinkStage.scanning;
  bool _nfcDisabled = false;
  bool _linked = false;
  bool _closed = false;

  SpoolmanIdentifiableDtoMixin get _entity => widget.entity;

  /// What the tag should say: the spool with its filament, or just the filament.
  SpoolmanTagContent get _content => switch (_entity) {
    GetSpool(:final id, :final filament) => SpoolmanTagContent(spoolId: id, filamentId: filament.id),
    _ => SpoolmanTagContent(filamentId: _entity.id),
  };

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  void _show(_LinkStage stage) {
    if (mounted && !_closed) setState(() => _stage = stage);
  }

  void _close([_LinkOutcome? outcome]) {
    if (_closed) return;
    _closed = true;
    if (mounted) Navigator.of(context).pop(outcome);
  }

  Future<void> _cancel() async {
    // A tag that is linked stays linked, only the writing is given up
    _close(_linked ? const _LinkOutcome() : null);
    await _reader.finish();
  }

  Future<void> _run() async {
    try {
      if (await _reader.state() != NfcState.available) {
        if (mounted) setState(() => _nfcDisabled = true);
        return;
      }

      final tag = await _reader.read(iosAlertMessage: tr('pages.spoolman.tags.scan.ios_hint'));
      if (tag == null || _closed) {
        await _cancel();
        return;
      }

      _show(_LinkStage.linking);
      if (!await _linkTo(tag)) {
        await _cancel();
        return;
      }
      _linked = true;

      var written = false;
      NfcTagWriteError? writeError;
      final reader = _reader;
      if (reader is NfcTagWriter && tag.content != _content && !_closed) {
        _show(_LinkStage.writing);
        try {
          written = await reader.write(
            tag.uid,
            _content,
            iosAlertMessage: tr('pages.spoolman.tags.write_again'),
            onWaitingForTag: () => _show(_LinkStage.holdAgain),
          );
        } on NfcTagWriteException catch (e) {
          talker.warning('[Spoolman ${widget.machineUUID}] Could not write the tag ${tag.uid}: $e');
          writeError = e.error;
        }
      }

      await _reader.finish(iosAlertMessage: tr('pages.spoolman.tags.linked'));
      _close(_LinkOutcome(written: written, writeError: writeError));
    } catch (e, s) {
      talker.error('[Spoolman ${widget.machineUUID}] Could not link a tag', e, s);
      await _reader.finish(iosErrorMessage: tr('pages.spoolman.tags.error', args: ['$e']));
      _close(_LinkOutcome(error: e));
    }
  }

  /// Links the [tag] to the entity. A tag that is linked to something else is moved if the user agrees, false if not.
  Future<bool> _linkTo(ScannedTag tag) async {
    try {
      await _service.linkTag(_entity, tag.uid, format: tag.format);
      return true;
    } on SpoolmanException catch (e) {
      if (!e.isConflict) rethrow;
    }

    // Moonraker passes on that the tag is taken, but not by what
    final SpoolmanIdentifiableDtoMixin? holder =
        (await _service.spoolsByTag(tag.uid)).firstOrNull ?? (await _service.filamentsByTag(tag.uid)).firstOrNull;
    final confirmed = await ref
        .read(dialogServiceProvider)
        .showConfirm(
          title: tr('pages.spoolman.tags.move.title'),
          body: switch (holder) {
            GetSpool(:final id, :final filament) => tr(
              'pages.spoolman.tags.move.spool',
              args: ['$id', spoolmanFilamentName(filament)],
            ),
            final GetFilament filament => tr(
              'pages.spoolman.tags.move.filament',
              args: [spoolmanFilamentName(filament)],
            ),
            _ => tr('pages.spoolman.tags.move.unknown'),
          },
          actionLabel: tr('pages.spoolman.tags.move.action'),
        );
    if (confirmed?.confirmed != true || holder == null) return false;

    await _service.unlinkTag(holder, tag.uid);
    await _service.linkTag(_entity, tag.uid, format: tag.format);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);

    return AlertDialog(
      icon: const Icon(Icons.nfc),
      title: const Text('pages.spoolman.tags.scan.title').tr(),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _nfcDisabled
                ? 'pages.spoolman.tags.scan.disabled'
                : switch (_stage) {
                    _LinkStage.holdAgain => 'pages.spoolman.tags.write_again',
                    _ => 'pages.spoolman.tags.scan.hint',
                  },
            textAlign: TextAlign.center,
            style: themeData.textTheme.bodyMedium,
          ).tr(),
          // The phone talks to Spoolman or to the tag
          if (_stage == _LinkStage.linking || _stage == _LinkStage.writing)
            const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
        ],
      ),
      actions: [
        TextButton(
          // A request to Spoolman can not be taken back
          onPressed: _stage == _LinkStage.linking ? null : _cancel,
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
      ],
    );
  }
}
