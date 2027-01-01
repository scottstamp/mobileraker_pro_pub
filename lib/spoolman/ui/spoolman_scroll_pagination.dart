/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/data/dto/pagination_result.dart';
import 'package:common/ui/components/simple_error_widget.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/get_vendor.dart';
import '../dto/spoolman_dto_mixin.dart';
import '../dto/spoolman_filter.dart';
import '../service/spoolman_service.dart';
import 'spool_list_entry_shimmer.dart';
import 'spool_tile.dart';

enum SpoolmanListType { spools, filaments, vendors }

/// A page of the list of the [type], the same request for every widget that shows the list.
AsyncValue<PaginationResult<SpoolmanIdentifiableDtoMixin>> watchSpoolmanPage(
  WidgetRef ref,
  String machineUUID,
  SpoolmanListType type, {
  required int page,
  required int pageSize,
  SpoolmanFilter? filters,
}) => switch (type) {
  SpoolmanListType.spools => ref.watch(
    spoolListProvider(machineUUID, page: page, pageSize: pageSize, filters: filters),
  ),
  SpoolmanListType.filaments => ref.watch(
    filamentListProvider(machineUUID, page: page, pageSize: pageSize, filters: filters),
  ),
  SpoolmanListType.vendors => ref.watch(
    vendorListProvider(machineUUID, page: page, pageSize: pageSize, filters: filters),
  ),
};

/// The entry of a Spoolman list for a spool, filament or manufacturer.
class SpoolmanListEntry extends StatelessWidget {
  const SpoolmanListEntry({
    super.key,
    required this.entity,
    this.onTap,
    this.selected = false,
    this.active = false,
    this.padding,
  });

  final SpoolmanIdentifiableDtoMixin entity;
  final void Function(SpoolmanIdentifiableDtoMixin)? onTap;
  final bool selected;

  /// Only for spools: it is the active one
  final bool active;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap == null ? null : () => this.onTap!(entity);

    return switch (entity) {
      final GetSpool spool => SpoolTile(
        spool: spool,
        onTap: onTap,
        selected: selected,
        active: active,
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),
      final GetFilament filament => FilamentTile(filament: filament, onTap: onTap, selected: selected, padding: padding),
      final GetVendor vendor => VendorTile(vendor: vendor, onTap: onTap, selected: selected, padding: padding),
      _ => const SizedBox.shrink(),
    };
  }
}

/// True if both are the same entity of Spoolman. IDs are only unique per kind of entity.
bool isSameSpoolmanEntity(SpoolmanIdentifiableDtoMixin? a, SpoolmanIdentifiableDtoMixin? b) =>
    a != null && b != null && a.runtimeType == b.runtimeType && a.id == b.id;

/// All spools, filaments or manufacturers matching the [filters]. The list loads its pages as they scroll into view.
class SpoolmanScrollPagination extends ConsumerWidget {
  const SpoolmanScrollPagination({
    super.key,
    required this.machineUUID,
    required this.type,
    this.scrollController,
    EdgeInsets? padding,
    this.onEntryTap,
    this.filters,
    this.selected,
    this.header,
  }) : padding = padding ?? EdgeInsets.zero;

  static const pageSize = 25;

  /// A sliver shown above the list, e.g. a floating header.
  final Widget? header;
  final SpoolmanListType type;
  final String machineUUID;
  final ScrollController? scrollController;
  final EdgeInsets padding;
  final SpoolmanFilter? filters;
  final Function(SpoolmanIdentifiableDtoMixin)? onEntryTap;
  final SpoolmanIdentifiableDtoMixin? selected;

  AsyncValue<PaginationResult<SpoolmanIdentifiableDtoMixin>> _page(WidgetRef ref, int page) =>
      watchSpoolmanPage(ref, machineUUID, type, page: page, pageSize: pageSize, filters: filters);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The first page knows how many entries there are in total
    final firstPage = _page(ref, 0);
    final activeSpoolId = type == SpoolmanListType.spools
        ? ref.watch(activeSpoolProvider(machineUUID).select((spool) => spool.value?.id))
        : null;

    final Widget body = switch (firstPage) {
      AsyncValue(value: final first?) when first.items.isEmpty => SliverFillRemaining(
        hasScrollBody: false,
        child: SpoolmanListMessage.empty(type),
      ),
      AsyncValue(value: final first?) => SliverPadding(
        padding: padding.copyWith(left: 0, right: 0),
        sliver: SliverList.builder(
          itemCount: first.totalItems ?? first.items.length,
          itemBuilder: (context, index) => Consumer(
            builder: (context, ref, _) {
              final entity = _page(ref, index ~/ pageSize).value?.items.elementAtOrNull(index % pageSize);
              if (entity == null) {
                return SpoolListEntryShimmer(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8));
              }

              return SpoolmanListEntry(
                entity: entity,
                onTap: onEntryTap,
                selected: isSameSpoolmanEntity(selected, entity),
                active: activeSpoolId == entity.id,
              );
            },
          ),
        ),
      ),
      AsyncError(:final error) => SliverFillRemaining(
        hasScrollBody: false,
        child: SpoolmanListMessage.error(type, error),
      ),
      _ => SliverList.builder(
        itemCount: 8,
        itemBuilder: (_, _) => const SpoolListEntryShimmer(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
      ),
    };

    return CustomScrollView(controller: scrollController, slivers: [?header, body]);
  }
}

/// Shown instead of a Spoolman list that is empty or could not be loaded.
class SpoolmanListMessage extends StatelessWidget {
  const SpoolmanListMessage({super.key, required this.title, this.body});

  factory SpoolmanListMessage.empty(SpoolmanListType type) => SpoolmanListMessage(
    title: tr(switch (type) {
      SpoolmanListType.spools => 'pages.spoolman.no_spools',
      SpoolmanListType.filaments => 'pages.spoolman.no_filaments',
      SpoolmanListType.vendors => 'pages.spoolman.no_vendors',
    }),
  );

  factory SpoolmanListMessage.error(SpoolmanListType type, Object error) => SpoolmanListMessage(
    title: switch (type) {
      SpoolmanListType.spools => tr('pages.spoolman.error_loading_spools'),
      SpoolmanListType.filaments => tr('pages.spoolman.error_loading_filaments'),
      SpoolmanListType.vendors => tr('pages.dashboard.control.spoolman_card.provider_error_title'),
    },
    body: '$error',
  );

  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: SimpleErrorWidget(
          title: Text(title, textAlign: TextAlign.center),
          body: Text(body ?? '', maxLines: 6, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
