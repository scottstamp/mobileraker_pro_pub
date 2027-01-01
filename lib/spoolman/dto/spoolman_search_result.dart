/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:freezed_annotation/freezed_annotation.dart';

import 'get_filament.dart';
import 'get_spool.dart';
import 'get_vendor.dart';

part 'spoolman_search_result.freezed.dart';

/// What a search over everything in Spoolman found (`GET /v1/search`, Spoolman v0.26.0+), best matches first.
@freezed
sealed class SpoolmanSearchResult with _$SpoolmanSearchResult {
  const SpoolmanSearchResult._();

  const factory SpoolmanSearchResult({
    @Default(<GetSpool>[]) List<GetSpool> spools,
    @Default(<GetFilament>[]) List<GetFilament> filaments,
    @Default(<GetVendor>[]) List<GetVendor> vendors,
  }) = _SpoolmanSearchResult;

  /// Spoolman wraps every hit together with the field that matched: `{"spool": {...}, "match_field": "comment"}`.
  factory SpoolmanSearchResult.fromJson(Map<String, dynamic> json) {
    List<T> hits<T>(String category, String entity, T Function(Map<String, dynamic>) fromJson) => [
      for (final hit in json[category] as List? ?? const [])
        fromJson(((hit as Map)[entity] as Map).cast<String, dynamic>()),
    ];

    return SpoolmanSearchResult(
      spools: hits('spools', 'spool', GetSpool.fromJson),
      filaments: hits('filaments', 'filament', GetFilament.fromJson),
      vendors: hits('vendors', 'vendor', GetVendor.fromJson),
    );
  }

  bool get isEmpty => spools.isEmpty && filaments.isEmpty && vendors.isEmpty;
}
