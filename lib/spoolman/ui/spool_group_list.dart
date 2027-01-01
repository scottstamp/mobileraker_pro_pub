/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

// ignore_for_file: prefer-single-widget-per-file

import 'package:common/ui/components/spool_widget.dart';
import 'package:common/util/extensions/number_format_extension.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../dto/get_filament.dart';
import '../dto/get_spool.dart';
import '../dto/spool_group.dart';
import '../dto/spoolman_dto_mixin.dart';
import '../dto/spoolman_filter.dart';
import '../service/spoolman_service.dart';
import 'spool_list_entry_shimmer.dart';
import 'spool_tile.dart';
import 'spoolman_scroll_pagination.dart';

/// The spools matching the [filters] grouped by [groupBy] (Spoolman v0.26.0+).
///
/// Every group shows what Spoolman summed up over its spools. The spools themselves are loaded once a group is
/// expanded. The groups of filaments and manufacturers open those with a tap on their header.
class SpoolGroupList extends HookConsumerWidget {
  const SpoolGroupList({
    super.key,
    required this.machineUUID,
    required this.groupBy,
    this.filters,
    this.scrollController,
    this.onEntryTap,
    this.onAddSpool,
    this.selected,
    this.header,
  });

  static const pageSize = 25;

  final String machineUUID;
  final SpoolGroupBy groupBy;

  /// A sliver shown above the groups, e.g. a floating header.
  final Widget? header;
  final SpoolmanFilter? filters;
  final ScrollController? scrollController;
  final void Function(SpoolmanIdentifiableDtoMixin)? onEntryTap;
  final void Function(GetFilament)? onAddSpool;
  final SpoolmanIdentifiableDtoMixin? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The groups of another axis are other groups, even if their key is the same
    final expanded = useState(const <(SpoolGroupBy, String?)>{});

    final firstPage = ref.watch(
      spoolGroupListProvider(machineUUID, groupBy, page: 0, pageSize: pageSize, filters: filters),
    );

    final Widget body = switch (firstPage) {
      AsyncValue(value: final first?) when first.items.isEmpty => SliverFillRemaining(
        hasScrollBody: false,
        child: SpoolmanListMessage.empty(SpoolmanListType.spools),
      ),
      AsyncValue(value: final first?) => SliverList.builder(
        itemCount: first.totalItems ?? first.items.length,
        itemBuilder: (context, index) => Consumer(
          builder: (context, ref, _) {
            final group = ref
                .watch(
                  spoolGroupListProvider(
                    machineUUID,
                    groupBy,
                    page: index ~/ pageSize,
                    pageSize: pageSize,
                    filters: filters,
                  ),
                )
                .value
                ?.items
                .elementAtOrNull(index % pageSize);
            if (group == null) {
              return const SpoolListEntryShimmer(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12));
            }

            final id = (groupBy, group.key);
            return _Group(
              key: ValueKey(id),
              machineUUID: machineUUID,
              groupBy: groupBy,
              group: group,
              filters: filters,
              expanded: expanded.value.contains(id),
              onToggle: () => expanded.value = {
                for (final other in expanded.value)
                  if (other != id) other,
                if (!expanded.value.contains(id)) id,
              },
              onEntryTap: onEntryTap,
              onAddSpool: onAddSpool,
              selected: selected,
            );
          },
        ),
      ),
      AsyncError(:final error) => SliverFillRemaining(
        hasScrollBody: false,
        child: SpoolmanListMessage.error(SpoolmanListType.spools, error),
      ),
      _ => SliverList.builder(
        itemCount: 6,
        itemBuilder: (_, _) => const SpoolListEntryShimmer(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
      ),
    };

    return CustomScrollView(controller: scrollController, slivers: [?header, body]);
  }
}

class _Group extends HookConsumerWidget {
  const _Group({
    super.key,
    required this.machineUUID,
    required this.groupBy,
    required this.group,
    required this.filters,
    required this.expanded,
    required this.onToggle,
    required this.onEntryTap,
    required this.onAddSpool,
    required this.selected,
  });

  static const _spoolPageSize = 20;

  final String machineUUID;
  final SpoolGroupBy groupBy;
  final SpoolGroup group;
  final SpoolmanFilter? filters;
  final bool expanded;
  final VoidCallback onToggle;
  final void Function(SpoolmanIdentifiableDtoMixin)? onEntryTap;
  final void Function(GetFilament)? onAddSpool;
  final SpoolmanIdentifiableDtoMixin? selected;

  /// The filament or manufacturer the group is about, the other axes are plain values.
  SpoolmanIdentifiableDtoMixin? get _entity => group.filament ?? group.vendor;

  /// The spools of the group: the filters of the list narrowed down to the group. The used spools come first, the
  /// unused ones after them can be folded.
  SpoolmanFilter get _spoolFilter => SpoolmanFilter({
    ...?filters?.filters,
    ...groupBy.spoolFilterFor(group.key),
    'sort': 'used_weight:desc,id:asc',
  });

  String get _title => switch (groupBy) {
    SpoolGroupBy.filament => group.filament?.name ?? '#${group.key}',
    SpoolGroupBy.vendor => group.vendor?.name ?? tr('pages.spoolman.groups.no_vendor'),
    SpoolGroupBy.material => group.key ?? tr('pages.spoolman.groups.no_material'),
    SpoolGroupBy.location => group.key ?? tr('pages.spoolman.groups.no_location'),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeData = Theme.of(context);
    final colorScheme = themeData.colorScheme;
    final numberFormat = spoolmanWeightFormat(context);
    final entity = _entity;
    final filament = group.filament;
    // What a group of plain values is made of is only known from its spools
    final isValueGroup = groupBy != SpoolGroupBy.filament;

    final pageCount = useState(1);
    final unfolded = useState(const <_FoldKey>{});
    final spoolFilter = _spoolFilter;
    final pages = [
      if (expanded || isValueGroup)
        for (var page = 0; page < (expanded ? pageCount.value : 1); page++)
          ref.watch(spoolListProvider(machineUUID, page: page, pageSize: _spoolPageSize, filters: spoolFilter)),
    ];
    final spools = [
      for (final page in pages) ...?page.value?.items,
    ];

    final String subtitle;
    if (filament != null) {
      subtitle = [?filament.vendor?.name, ?filament.material].join(' – ');
    } else if (group.lastUsed != null) {
      final date = DateFormat.yMMMd(context.locale.toStringWithSeparator()).format(group.lastUsed!.toLocal());
      subtitle = tr('pages.spoolman.groups.last_used', args: [date]);
    } else {
      subtitle = tr('pages.spoolman.groups.never_used');
    }

    final colors = <Color>{
      for (final spool in spools) ?spoolmanColor(spool.filament.colorHex),
    }.take(8);

    final counts = [
      plural('pages.spoolman.groups.spools', group.spoolCount),
      tr('pages.spoolman.groups.in_use', args: ['${group.inUseCount}']),
    ].join(' · ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: isSameSpoolmanEntity(selected, entity)
              ? colorScheme.secondaryContainer.withValues(alpha: 0.6)
              : Colors.transparent,
          child: InkWell(
            // A filament or manufacturer has details to open, a plain value only its spools
            onTap: entity != null && onEntryTap != null ? () => onEntryTap!(entity) : onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  switch (groupBy) {
                    SpoolGroupBy.filament => SpoolWidget(color: spoolmanSpoolColor(filament?.colorHex), height: 40),
                    SpoolGroupBy.vendor => _icon(Icons.factory_outlined, colorScheme),
                    SpoolGroupBy.material => _icon(Icons.category_outlined, colorScheme),
                    SpoolGroupBy.location => _icon(Icons.place_outlined, colorScheme),
                  },
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _title,
                          style: themeData.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            style: themeData.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (isValueGroup) ...[const SizedBox(width: 12), _Colors(key: const Key('colors'), colors: colors)],
                ],
              ),
            ),
          ),
        ),
        InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                // In line with the title of the group
                const SizedBox(width: 30),
                Expanded(
                  child: Text(
                    counts,
                    style: themeData.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ),
                if (group.totalRemainingWeight != null)
                  Text(numberFormat.formatGrams(group.totalRemainingWeight!), style: themeData.textTheme.bodyMedium),
                const SizedBox(width: 4),
                Icon(expanded ? Icons.expand_less : Icons.expand_more, color: colorScheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
        if (expanded) ..._expandedBody(context, ref, pages, spools, pageCount, unfolded),
        const Divider(height: 1),
      ],
    );
  }

  List<Widget> _expandedBody(
    BuildContext context,
    WidgetRef ref,
    List<AsyncValue<dynamic>> pages,
    List<GetSpool> spools,
    ValueNotifier<int> pageCount,
    ValueNotifier<Set<_FoldKey>> unfolded,
  ) {
    final themeData = Theme.of(context);
    final numberFormat = spoolmanWeightFormat(context);
    final activeSpoolId = ref.watch(activeSpoolProvider(machineUUID).select((spool) => spool.value?.id));
    final showFilament = groupBy != SpoolGroupBy.filament;
    final filament = group.filament;

    final last = pages.last;
    final isLoading = last.isLoading && !last.hasValue;
    final left = group.spoolCount - spools.length;

    const spoolPadding = EdgeInsets.fromLTRB(46, 6, 16, 6);

    // Unused spools of the same filament with the same amount at the same place are the same to pick from
    final identical = <_FoldKey, List<GetSpool>>{};
    for (final spool in spools) {
      if (spool.usedWeight == 0) (identical[_foldKey(spool)] ??= []).add(spool);
    }
    bool isFolded(GetSpool spool) =>
        spool.usedWeight == 0 && identical[_foldKey(spool)]!.length > 1 && !unfolded.value.contains(_foldKey(spool));

    return [
      if (last case AsyncError(:final error) when !last.hasValue)
        SpoolmanListMessage.error(SpoolmanListType.spools, error),
      for (final spool in spools)
        if (!isFolded(spool))
          SpoolTile(
            spool: spool,
            showFilament: showFilament,
            padding: spoolPadding,
            active: activeSpoolId == spool.id,
            selected: isSameSpoolmanEntity(selected, spool),
            onTap: onEntryTap == null ? null : () => onEntryTap!(spool),
          )
        else if (identical[_foldKey(spool)]!.first == spool)
          SpoolmanEntry(
            padding: spoolPadding,
            onTap: () => unfolded.value = {...unfolded.value, _foldKey(spool)},
            leading: SpoolWidget(color: spoolmanSpoolColor(spool.filament.colorHex), height: 32),
            title: Text(
              plural(
                'pages.spoolman.groups.unused_identical',
                identical[_foldKey(spool)]!.length,
                args: [
                  '${identical[_foldKey(spool)]!.length}',
                  spool.remainingWeight == null ? '–' : numberFormat.formatGrams(spool.remainingWeight!),
                ],
              ),
              style: themeData.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: [
              if (showFilament) ?spool.filament.name,
              identical[_foldKey(spool)]!.map((it) => '#${it.id}').join(', '),
            ].join(' · '),
            trailing: Icon(Icons.unfold_more, color: themeData.colorScheme.onSurfaceVariant),
          ),
      if (isLoading) const SpoolListEntryShimmer(padding: spoolPadding),
      if (!isLoading && spools.isEmpty && !last.hasError)
        Padding(
          padding: spoolPadding,
          child: Text('pages.spoolman.groups.no_spools', style: themeData.textTheme.bodySmall).tr(),
        ),
      if ((!isLoading && left > 0 && last.value?.hasNextPage == true) || (filament != null && onAddSpool != null))
        Padding(
          padding: const EdgeInsets.only(left: 34, right: 8),
          child: Row(
            children: [
              if (!isLoading && left > 0 && last.value?.hasNextPage == true)
                TextButton(
                  onPressed: () => pageCount.value++,
                  child: const Text('pages.spoolman.groups.load_more').tr(args: ['$left']),
                ),
              const Spacer(),
              if (filament != null && onAddSpool != null)
                TextButton.icon(
                  onPressed: () => onAddSpool!(filament),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('pages.spoolman.spoolman_actions.add_spool').tr(),
                ),
            ],
          ),
        ),
    ];
  }

  static Widget _icon(IconData icon, ColorScheme colorScheme) =>
      SizedBox(width: 18, child: Center(child: Icon(icon, color: colorScheme.onSurfaceVariant)));

  static _FoldKey _foldKey(GetSpool spool) => (spool.filament.id, spool.remainingWeight, spool.location);
}

/// Filament, what is left and where: unused spools that share all of it are interchangeable.
typedef _FoldKey = (int filamentId, double? remainingWeight, String? location);

/// The colors of the spools of a group.
class _Colors extends StatelessWidget {
  const _Colors({super.key, required this.colors});

  final Iterable<Color> colors;

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outlineVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final color in colors)
          Padding(
            padding: const EdgeInsets.only(left: 3),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: outline),
              ),
              child: const SizedBox.square(dimension: 12),
            ),
          ),
      ],
    );
  }
}
