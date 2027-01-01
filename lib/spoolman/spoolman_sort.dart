/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/enums/sort_kind_enum.dart';
import 'package:common/data/enums/sort_mode_enum.dart';
import 'package:common/data/model/sort_configuration.dart';

/// The Spoolman lists that can be sorted, each with its sort modes and default order.
enum SpoolmanSortTarget {
  spools(SortConfiguration(SortMode.spoolId, SortKind.ascending)),
  spoolGroups(SortConfiguration(SortMode.name, SortKind.ascending)),
  filaments(SortConfiguration(SortMode.spoolId, SortKind.ascending)),
  vendors(SortConfiguration(SortMode.spoolId, SortKind.ascending));

  const SpoolmanSortTarget(this.defaultSort);

  final SortConfiguration defaultSort;

  List<SortMode> get modes => switch (this) {
    spools => SortMode.availableForSpools(),
    spoolGroups => SortMode.availableForSpoolGroups(),
    filaments => SortMode.availableForSpoolmanFilaments(),
    vendors => SortMode.availableForSpoolmanVendors(),
  };

  /// Spoolman's `sort` query value: `<field>:<asc|desc>`, comma separated. Null for a mode the list does not have.
  ///
  /// Entities get their ID as last field, so that equal values keep their order across the pages of a list.
  String? query(SortConfiguration sort) {
    final fields = switch ((this, sort.mode)) {
      (spools || filaments || vendors, SortMode.spoolId) => const ['id'],
      (spools || filaments || vendors, SortMode.spoolRegistered) => const ['registered'],
      (spools, SortMode.name) => const ['filament.vendor.name', 'filament.name'],
      (spools, SortMode.spoolLastUsed) => const ['last_used'],
      (spools, SortMode.spoolRemainingWeight) => const ['remaining_weight'],
      (spools, SortMode.spoolLocation) => const ['location'],
      (spoolGroups, SortMode.name) => const ['group.title'],
      (spoolGroups, SortMode.spoolLastUsed) => const ['group.last_used'],
      (spoolGroups, SortMode.spoolRemainingWeight) => const ['group.total_remaining'],
      (spoolGroups, SortMode.spoolCount) => const ['group.spool_count'],
      (filaments || vendors, SortMode.name) => const ['name'],
      (filaments, SortMode.spoolmanVendor) => const ['vendor.name'],
      (filaments, SortMode.spoolmanMaterial) => const ['material'],
      (filaments, SortMode.spoolmanPrice) => const ['price'],
      _ => null,
    };
    if (fields == null) return null;

    final direction = sort.kind == SortKind.ascending ? 'asc' : 'desc';
    return [
      for (final field in fields) '$field:$direction',
      if (this != spoolGroups && sort.mode != SortMode.spoolId) 'id:asc',
    ].join(',');
  }
}
