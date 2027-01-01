/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'dart:async';

import 'package:common/service/ui/bottom_sheet_service_interface.dart';
import 'package:common/service/ui/snackbar_service_interface.dart';
import 'package:common/ui/components/sheet_search_header.dart';
import 'package:common/util/logger.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/spoolman_search_result.dart';
import '../nfc/nfc_tag_reader.dart';
import '../nfc/spoolman_tag_content.dart';
import '../service/spoolman_service.dart';
import 'spool_list_entry_shimmer.dart';
import 'spool_tile.dart';

export 'spool_tile.dart' show SpoolTile;

enum _Page { spools, qr, nfc }

/// What a [SelectSpoolmanSheet] that only picks a spool is opened with.
class PickSpoolSheetArgs {
  const PickSpoolSheetArgs({required this.machineUUID, this.selectedSpoolId});

  final String machineUUID;

  /// The spool that is picked right now, it is marked and listed first
  final int? selectedSpoolId;
}

/// Picks a spool: from the list of all spools, by the QR code of a spool or by an NFC tag linked to it.
///
/// By default it picks the spool Moonraker books the used filament on, and pops with the spool once Moonraker has it
/// as the active one. With [activate] off it only pops with the spool, for a caller that does something else with it.
class SelectSpoolmanSheet extends HookConsumerWidget {
  const SelectSpoolmanSheet({super.key, required this.machineUUID, this.activate = true, this.selectedSpoolId});

  SelectSpoolmanSheet.pick({super.key, required PickSpoolSheetArgs args})
    : machineUUID = args.machineUUID,
      activate = false,
      selectedSpoolId = args.selectedSpoolId;

  final String machineUUID;

  /// Make the picked spool the active one of Moonraker
  final bool activate;

  /// Without [activate]: the spool that is picked right now, instead of the active one of Moonraker
  final int? selectedSpoolId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = useState(_Page.spools);
    // Keeps the service, and with it the answers it already has, while the sheet is open
    final service = ref.watch(spoolmanServiceProvider(machineUUID));

    /// Closes the sheet with the [spool], after making it the active one if the sheet is to [activate]. A failure
    /// is shown, the sheet stays open.
    Future<void> select(GetSpool spool) async {
      final snackBarService = ref.read(snackBarServiceProvider);
      try {
        if (activate) await service.setActiveSpool(spool);
        if (context.mounted) context.pop(BottomSheetResult.confirmed(spool));
      } catch (e) {
        talker.warning('[Spoolman $machineUUID] Could not set spool ${spool.id} active: $e');
        snackBarService.show(
          SnackBarConfig(
            type: SnackbarType.error,
            title: tr('bottom_sheets.select_spool.set_active_error'),
            message: '$e',
          ),
        );
      }
    }

    void back() => page.value = _Page.spools;

    // The spool that is marked as the current one
    final currentSpoolId = activate
        ? ref.watch(activeSpoolProvider(machineUUID).select((spool) => spool.value?.id))
        : selectedSpoolId;

    return switch (page.value) {
      _Page.spools => _SpoolsPage(
        machineUUID: machineUUID,
        currentSpoolId: currentSpoolId,
        onSelect: select,
        onScanQr: () => page.value = _Page.qr,
        onScanNfc: () => page.value = _Page.nfc,
      ),
      _Page.qr => _QrPage(machineUUID: machineUUID, onSelect: select, onBack: back),
      _Page.nfc => _NfcPage(
        machineUUID: machineUUID,
        currentSpoolId: currentSpoolId,
        selectLabel: activate
            ? 'bottom_sheets.select_spool.set_active'
            : 'pages.dashboard.control.spoolman_card.select_spool',
        onSelect: select,
        onBack: back,
      ),
    };
  }
}

/// The order of the spools to pick from: the active one, then the ones used most recently, then the newest.
int Function(GetSpool, GetSpool) _pickOrder(int? activeSpoolId) => (a, b) {
  if ((a.id == activeSpoolId) != (b.id == activeSpoolId)) return a.id == activeSpoolId ? -1 : 1;
  if (a.lastUsed != null || b.lastUsed != null) {
    if (a.lastUsed == null) return 1;
    if (b.lastUsed == null) return -1;
    final byLastUsed = b.lastUsed!.compareTo(a.lastUsed!);
    if (byLastUsed != 0) return byLastUsed;
  }
  final byRegistered = b.registered.compareTo(a.registered);
  return byRegistered != 0 ? byRegistered : b.id.compareTo(a.id);
};

class _SpoolsPage extends HookConsumerWidget {
  const _SpoolsPage({
    required this.machineUUID,
    required this.currentSpoolId,
    required this.onSelect,
    required this.onScanQr,
    required this.onScanNfc,
  });

  final String machineUUID;

  /// The spool that is marked and listed first
  final int? currentSpoolId;
  final Future<void> Function(GetSpool) onSelect;
  final VoidCallback onScanQr;
  final VoidCallback onScanNfc;

  static const _entryPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 8);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = Theme.of(context);
    final spoolList = ref.watch(spoolListProvider(machineUUID));
    final activeSpoolId = currentSpoolId;
    final serverInfo = ref.watch(spoolmanServerInfoProvider(machineUUID)).value;
    final service = ref.watch(spoolmanServiceProvider(machineUUID));

    final reader = ref.watch(nfcTagReaderProvider);
    final nfcState = useFuture(useMemoized(reader.state, [reader])).data;
    // Tags are linked in Spoolman since v0.27.0
    final canScanNfc =
        serverInfo != null &&
        serverInfo.compareVersion(0, 27, 0) >= 0 &&
        nfcState != null &&
        nfcState != NfcState.unsupported;

    final search = useTextEditingController();
    final query = useDebounced(useValueListenable(search).text.trim(), const Duration(milliseconds: 400)) ?? '';
    final material = useState<String?>(null);

    final spools = useMemoized(
      () => [...?spoolList.value?.items]..sort(_pickOrder(activeSpoolId)),
      [spoolList.value, activeSpoolId],
    );

    // The most common materials first, the ones with as many spools in the order Spoolman lists them
    final materials = useMemoized(() {
      final counts = <String, int>{};
      for (final spool in spoolList.value?.items ?? const <GetSpool>[]) {
        final name = spool.filament.material;
        if (name != null && name.isNotEmpty) counts[name] = (counts[name] ?? 0) + 1;
      }
      final order = counts.keys.toList();
      return [...order]..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : order.indexOf(a).compareTo(order.indexOf(b));
      });
    }, [spoolList.value]);

    // Spoolman searches everything it knows about a spool since v0.26.0, the text of its comment for example
    final serverSearch = useMemoized(
      () => query.isEmpty || serverInfo?.supportsSearch != true ? null : _search(service, query),
      [query, serverInfo?.supportsSearch, service],
    );
    final serverHits = useFuture(serverSearch);
    final isSearching = serverSearch != null && serverHits.connectionState != ConnectionState.done;

    final List<GetSpool> matches;
    if (query.isEmpty) {
      matches = spools;
    } else if (serverSearch != null && serverHits.data != null) {
      matches = _spoolsOf(serverHits.data!, spools);
    } else {
      // Also what is left if the search of Spoolman failed
      matches = _localSearch(spools, query);
    }
    final shown = [
      for (final spool in matches)
        if (material.value == null || spool.filament.material == material.value) spool,
    ];

    final Widget body = switch (spoolList) {
      AsyncValue(hasValue: true) when spools.isEmpty => _message(context, tr('bottom_sheets.select_spool.no_spools')),
      AsyncValue(hasValue: true) when isSearching => const _Placeholders(padding: _entryPadding),
      AsyncValue(hasValue: true) when shown.isEmpty => _message(context, tr('bottom_sheets.select_spool.no_results')),
      AsyncValue(hasValue: true) => CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: MediaQuery.viewPaddingOf(context).copyWith(top: 0, left: 0, right: 0),
            sliver: SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (context, index) {
                final spool = shown[index];
                return SpoolTile(
                  key: ValueKey(spool.id),
                  spool: spool,
                  active: spool.id == activeSpoolId,
                  padding: _entryPadding,
                  onTap: () => onSelect(spool),
                );
              },
            ),
          ),
        ],
      ),
      AsyncError(:final error) => _message(
        context,
        tr('bottom_sheets.select_spool.error', args: ['$error']),
        color: themeData.colorScheme.error,
      ),
      _ => const _Placeholders(padding: _entryPadding),
    };

    return SheetContentScaffold(
      topBar: SheetSearchHeader(
        title: tr('bottom_sheets.select_spool.title'),
        subtitle: spoolList.hasValue ? plural('bottom_sheets.select_spool.available', spools.length) : null,
        search: search,
        searchAction: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canScanNfc)
              IconButton(
                tooltip: tr('bottom_sheets.select_spool.header.nfc'),
                icon: const Icon(Icons.nfc),
                onPressed: onScanNfc,
              ),
            IconButton(
              tooltip: tr('bottom_sheets.select_spool.header.qr'),
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: onScanQr,
            ),
          ],
        ),
        chips: [
          if (materials.length > 1) ...[
            ChoiceChip(
              label: Text(tr('bottom_sheets.select_spool.all')),
              selected: material.value == null,
              onSelected: (_) => material.value = null,
            ),
            for (final name in materials)
              ChoiceChip(
                label: Text(name),
                selected: material.value == name,
                onSelected: (selected) => material.value = selected ? name : null,
              ),
          ],
        ],
      ),
      body: body,
    );
  }

  /// IDs are written `#12` in the app, Spoolman finds a spool by its bare ID.
  static Future<SpoolmanSearchResult?> _search(SpoolmanService service, String query) async {
    try {
      return await service.search(query.split(RegExp(r'\s+')).map((term) => term.replaceFirst('#', '')).join(' '));
    } catch (e) {
      talker.warning('[Spoolman] The search of Spoolman failed, searching the loaded spools instead: $e');
      return null;
    }
  }

  /// The spools Spoolman found, followed by the spools of the filaments it found. Manufacturers are found through
  /// their filaments.
  static List<GetSpool> _spoolsOf(SpoolmanSearchResult hits, List<GetSpool> spools) {
    final byId = {for (final spool in spools) spool.id: spool};
    final found = <int, GetSpool>{
      for (final hit in hits.spools) hit.id: byId[hit.id] ?? hit,
    };
    for (final filament in hits.filaments) {
      for (final spool in spools) {
        if (spool.filament.id == filament.id) found.putIfAbsent(spool.id, () => spool);
      }
    }
    return found.values.toList();
  }

  /// The [spools] that have every word of the [query] in their ID, filament, manufacturer, material or location.
  static List<GetSpool> _localSearch(List<GetSpool> spools, String query) {
    final terms = query.toLowerCase().split(RegExp(r'\s+')).where((term) => term.isNotEmpty).toList();

    bool matches(GetSpool spool) {
      final text = [
        '#${spool.id}',
        ?spool.filament.vendor?.name,
        ?spool.filament.name,
        ?spool.filament.material,
        ?spool.location,
        ?spool.lotNr,
        ?spool.comment,
      ].join(' ').toLowerCase();
      return terms.every(text.contains);
    }

    return spools.where(matches).toList();
  }
}

Widget _message(BuildContext context, String text, {Color? color}) {
  final themeData = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.all(32),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: themeData.textTheme.bodyMedium?.copyWith(color: color ?? themeData.colorScheme.onSurfaceVariant),
    ),
  );
}

class _Placeholders extends StatelessWidget {
  const _Placeholders({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [for (var i = 0; i < 5; i++) SpoolListEntryShimmer(padding: padding)],
  );
}

/// The header of the pages that scan for a spool, with a way back to the list.
class _ScanHeader extends StatelessWidget {
  const _ScanHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => SheetSearchHeader(
    title: title,
    leading: IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      icon: const Icon(Icons.arrow_back),
      onPressed: onBack,
    ),
  );
}

/// Scans the QR code of a spool, the one Spoolman prints and this app shares: `web+spoolman:s-<id>`.
class _QrPage extends StatefulHookConsumerWidget {
  const _QrPage({required this.machineUUID, required this.onSelect, required this.onBack});

  final String machineUUID;
  final Future<void> Function(GetSpool) onSelect;
  final VoidCallback onBack;

  @override
  ConsumerState<_QrPage> createState() => _QrPageState();
}

class _QrPageState extends ConsumerState<_QrPage> {
  static final _spoolCode = RegExp(r'(?:web\+spoolman:s-|/spool/show/)(\d+)', caseSensitive: false);

  final MobileScannerController _camera = MobileScannerController();

  /// A code is looked up, the camera keeps seeing the same code meanwhile
  bool _busy = false;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final spoolId = capture.barcodes
        .map((code) => _spoolCode.firstMatch(code.rawValue ?? '')?.group(1))
        .nonNulls
        .map(int.parse)
        .firstOrNull;
    if (spoolId == null) return;

    _busy = true;
    final snackBarService = ref.read(snackBarServiceProvider);
    try {
      final spool = await ref.read(spoolmanServiceProvider(widget.machineUUID)).spool(spoolId);
      if (spool != null) {
        await widget.onSelect(spool);
      } else {
        snackBarService.show(
          SnackBarConfig(
            type: SnackbarType.warning,
            title: tr('bottom_sheets.select_spool.header.qr'),
            message: tr('bottom_sheets.select_spool.spool_id_not_found', args: ['$spoolId']),
          ),
        );
        // Time to move the camera away from the unknown code
        await Future.delayed(const Duration(seconds: 2));
      }
    } catch (e) {
      snackBarService.show(
        SnackBarConfig(
          type: SnackbarType.error,
          title: tr('bottom_sheets.select_spool.header.qr'),
          message: tr('bottom_sheets.select_spool.error', args: ['$e']),
        ),
      );
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeData = Theme.of(context);

    return SheetContentScaffold(
      topBar: _ScanHeader(title: tr('bottom_sheets.select_spool.header.qr'), onBack: widget.onBack),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 1,
              child: MobileScanner(
                controller: _camera,
                onDetect: _onDetect,
                placeholderBuilder: (context) => Center(
                  child: Text('bottom_sheets.select_spool.qr_loading', style: themeData.textTheme.bodySmall).tr(),
                ),
                errorBuilder: (context, error) => _message(
                  context,
                  tr(
                    'bottom_sheets.select_spool.qr_error',
                    args: [error.errorDetails?.message ?? error.errorCode.name],
                  ),
                  color: themeData.colorScheme.error,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a scan for an NFC tag came to.
sealed class _NfcResult {
  const _NfcResult();
}

class _NfcDisabled extends _NfcResult {
  const _NfcDisabled();
}

class _NfcNothingRead extends _NfcResult {
  const _NfcNothingRead();
}

class _NfcSpools extends _NfcResult {
  const _NfcSpools(this.spools);

  final List<GetSpool> spools;
}

class _NfcFilament extends _NfcResult {
  const _NfcFilament(this.filament, this.spools);

  final GetFilament filament;
  final List<GetSpool> spools;
}

class _NfcUnknown extends _NfcResult {
  const _NfcUnknown(this.tag);

  final ScannedTag tag;
}

class _NfcFailed extends _NfcResult {
  const _NfcFailed(this.error);

  final Object error;
}

/// Reads an NFC tag and offers the spool it is linked to in Spoolman, or the spools of the filament it is linked to.
/// A tag without a link is taken by what is written on it, see [SpoolmanTagContent].
class _NfcPage extends HookConsumerWidget {
  const _NfcPage({
    required this.machineUUID,
    required this.currentSpoolId,
    required this.selectLabel,
    required this.onSelect,
    required this.onBack,
  });

  final String machineUUID;
  final int? currentSpoolId;

  /// Translation key of the button that takes the spool of the tag
  final String selectLabel;
  final Future<void> Function(GetSpool) onSelect;
  final VoidCallback onBack;

  static const _entryPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 8);

  Future<_NfcResult> _scan(WidgetRef ref, int? activeSpoolId) async {
    final reader = ref.read(nfcTagReaderProvider);
    final service = ref.read(spoolmanServiceProvider(machineUUID));
    try {
      if (await reader.state() != NfcState.available) return const _NfcDisabled();

      final tag = await reader.read(iosAlertMessage: tr('pages.spoolman.tags.scan.ios_hint'));
      await reader.finish();
      if (tag == null) return const _NfcNothingRead();

      // What Spoolman links to the tag counts. What the tag says itself is only asked without a link: it may be
      // from an earlier life of the tag.
      final content = tag.content;
      final spools = await service.spoolsByTag(tag.uid);
      if (spools.isNotEmpty) return _NfcSpools(spools);

      final filaments = await service.filamentsByTag(tag.uid);
      if (filaments.isEmpty && content?.spoolId != null) {
        final written = await service.spool(content!.spoolId!);
        if (written != null) return _NfcSpools([written]);
      }

      final filament =
          filaments.firstOrNull ?? (content?.filamentId == null ? null : await service.filament(content!.filamentId!));
      if (filament == null) return _NfcUnknown(tag);

      final ofFilament = (await service.spoolList(filter: {'filament.id': filament.id})).items;
      return _NfcFilament(filament, [...ofFilament]..sort(_pickOrder(activeSpoolId)));
    } catch (e) {
      talker.warning('[Spoolman $machineUUID] Could not look up the NFC tag: $e');
      return _NfcFailed(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = Theme.of(context);
    final activeSpoolId = currentSpoolId;

    // Every attempt is a scan of its own
    final attempt = useState(0);
    final scan = useFuture(useMemoized(() => _scan(ref, activeSpoolId), [attempt.value]));
    final result = scan.connectionState == ConnectionState.done ? scan.data : null;

    Widget tile(GetSpool spool, {bool tappable = true}) => SpoolTile(
      key: ValueKey(spool.id),
      spool: spool,
      active: spool.id == activeSpoolId,
      padding: _entryPadding,
      onTap: tappable ? () => onSelect(spool) : null,
    );

    final content = switch (result) {
      // Still waiting for a tag
      null => [_message(context, tr('pages.spoolman.tags.scan.hint'))],
      _NfcNothingRead() => [_message(context, tr('pages.spoolman.tags.scan.hint'))],
      _NfcDisabled() => [_message(context, tr('pages.spoolman.tags.scan.disabled'))],
      _NfcSpools(:final spools) => [for (final spool in spools) tile(spool, tappable: spools.length > 1)],
      _NfcFilament(:final filament, :final spools) => [
        _message(
          context,
          tr(
            spools.isEmpty
                ? 'bottom_sheets.select_spool.nfc.filament_no_spools'
                : 'bottom_sheets.select_spool.nfc.filament_spools',
            args: [spoolmanFilamentName(filament)],
          ),
        ),
        for (final spool in spools) tile(spool),
      ],
      _NfcUnknown(:final tag) => [
        _message(context, tr('bottom_sheets.select_spool.nfc.no_match', args: [tag.displayUid])),
      ],
      _NfcFailed(:final error) => [
        _message(
          context,
          tr('bottom_sheets.select_spool.error', args: ['$error']),
          color: themeData.colorScheme.error,
        ),
      ],
    };

    const buttonSize = Size.fromHeight(48);
    final single = result is _NfcSpools && result.spools.length == 1 ? result.spools.single : null;

    return SheetContentScaffold(
      topBar: _ScanHeader(title: tr('bottom_sheets.select_spool.header.nfc'), onBack: onBack),
      body: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: content),
      ),
      bottomBarVisibility: const BottomBarVisibility.always(),
      bottomBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: buttonSize),
                  onPressed: result == null ? null : () => attempt.value++,
                  icon: const Icon(Icons.nfc),
                  label: const Text('bottom_sheets.select_spool.scan_again').tr(),
                ),
              ),
              if (single != null) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: buttonSize),
                    onPressed: () => onSelect(single),
                    child: Text(selectLabel).tr(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
