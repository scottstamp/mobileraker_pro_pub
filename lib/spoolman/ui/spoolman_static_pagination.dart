/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/spoolman_dto_mixin.dart';
import '../dto/spoolman_filter.dart';
import '../service/spoolman_service.dart';
import 'spool_list_entry_shimmer.dart';
import 'spoolman_scroll_pagination.dart';

/// The first [initialCount] spools, filaments or manufacturers matching the [filters], more of them on demand.
///
/// Not scrollable itself, it is meant as part of a page, e.g. the spools of a filament in its details.
class SpoolmanStaticPagination extends HookConsumerWidget {
  const SpoolmanStaticPagination({
    super.key,
    required this.machineUUID,
    required this.type,
    this.onEntryTap,
    this.initialCount = 5,
    this.filters,
    this.exclude,
  });

  final SpoolmanFilter? filters;
  final int initialCount;
  final SpoolmanListType type;
  final String machineUUID;
  final Function(SpoolmanIdentifiableDtoMixin)? onEntryTap;

  /// Left out of the list, e.g. the spool whose alternatives are listed.
  final SpoolmanIdentifiableDtoMixin? exclude;

  static const _entryPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 8);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Other filters are another list, which starts with its first page again
    final pageCount = useState(1);
    useEffect(() {
      pageCount.value = 1;
      return null;
    }, [machineUUID, type, filters]);

    final pages = [
      for (var page = 0; page < pageCount.value; page++)
        watchSpoolmanPage(ref, machineUUID, type, page: page, pageSize: initialCount, filters: filters),
    ];
    final activeSpoolId = type == SpoolmanListType.spools
        ? ref.watch(activeSpoolProvider(machineUUID).select((spool) => spool.value?.id))
        : null;

    final first = pages.first;
    if (first case AsyncError(:final error) when !first.hasValue) {
      return SpoolmanListMessage.error(type, error);
    }

    final entries = [
      for (final page in pages)
        for (final entity in page.value?.items ?? const <SpoolmanIdentifiableDtoMixin>[])
          if (!isSameSpoolmanEntity(exclude, entity)) entity,
    ];
    final last = pages.last;
    final isLoading = last.isLoading && !last.hasValue;

    if (entries.isEmpty && !isLoading && last.value?.hasNextPage != true) {
      return SpoolmanListMessage.empty(type);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entity in entries)
          SpoolmanListEntry(
            entity: entity,
            onTap: onEntryTap,
            active: activeSpoolId == entity.id,
            padding: _entryPadding,
          ),
        if (isLoading)
          for (var i = 0; i < (pageCount.value == 1 ? initialCount.clamp(1, 3) : 1); i++)
            const SpoolListEntryShimmer(padding: _entryPadding),
        if (!isLoading && last.value?.hasNextPage == true)
          Align(
            child: TextButton(onPressed: () => pageCount.value++, child: const Text('general.load_more').tr()),
          ),
      ],
    );
  }
}
