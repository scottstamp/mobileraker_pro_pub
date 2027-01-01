/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/service/machine_service.dart';
import 'package:common/util/logger.dart';
import 'package:hive_ce/hive.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/model/printer_group.dart';

part 'printer_group_service.g.dart';

/// The box is opened by the app on startup.
const printerGroupsBoxName = 'printer_groups';

/// The printer groups sorted by name. Emits again whenever a group is stored or removed.
@riverpod
Stream<List<PrinterGroup>> printerGroups(Ref ref) {
  final box = Hive.box<PrinterGroup>(printerGroupsBoxName);
  List<PrinterGroup> groups() =>
      box.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  // Listen before the first value is emitted, so no change in between is missed
  final controller = StreamController<List<PrinterGroup>>();
  final subscription = box.watch().listen((_) => controller.add(groups()));
  ref.onDispose(() {
    subscription.cancel();
    controller.close();
  });

  controller.add(groups());
  return controller.stream;
}

/// Local implementation: the groups are kept on the device.
class PrinterGroupService {
  PrinterGroupService(this._ref);

  final Ref _ref;

  Box<PrinterGroup> get _box => Hive.box<PrinterGroup>(printerGroupsBoxName);

  /// Stores the [group]. It replaces the group with the same uuid.
  Future<void> save(PrinterGroup group) => _box.put(group.uuid, group);

  Future<void> delete(PrinterGroup group) => _box.delete(group.uuid);

  /// Keeps the groups free of printers that were removed from the app.
  void initialize() {
    _ref.listen(allMachinesProvider, (_, next) {
      final machines = next.value;
      // Not known right now, e.g. the printers are still loading
      if (machines == null || next.isLoading || next.hasError) return;

      _removeUnknownPrinters({for (final machine in machines) machine.uuid});
    }, fireImmediately: true);
  }

  Future<void> _removeUnknownPrinters(Set<String> knownUuids) async {
    for (final group in _box.values.toList()) {
      final remaining = group.machineUUIDs.where(knownUuids.contains).toList();
      if (remaining.length == group.machineUUIDs.length) continue;

      talker.info(
        '[PrinterGroupService] Removing ${group.machineUUIDs.length - remaining.length} unknown printer(s) from group ${group.name}',
      );
      await _box.put(group.uuid, group.copyWith(machineUUIDs: remaining));
    }
  }
}

@Riverpod(keepAlive: true)
PrinterGroupService printerGroupService(Ref ref) => PrinterGroupService(ref);
