/*
 * Copyright (c) 2024-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/model/hive/dashboard_component.dart';
import 'package:common/data/model/hive/dashboard_component_type.dart';
import 'package:common/data/model/hive/dashboard_layout.dart';
import 'package:common/data/model/hive/dashboard_tab.dart';
import 'package:common/data/repository/dashboard_layout_hive_repository.dart';
import 'package:common/data/repository/dashboard_layout_repository.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/service/machine_service.dart';
import 'package:common/service/payment_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

part 'dashboard_layout_service.g.dart';

/// The layout stored for the machine. The default layout if it has none, or if it may not use custom layouts.
@riverpod
Future<DashboardLayout> dashboardLayoutForMachine(Ref ref, String machineUUID) async {
  // Read, not watched: the service invalidates this provider after saving, which a dependency on it would forbid
  final service = ref.read(dashboardLayoutServiceProvider);
  final repository = ref.watch(dashboardLayoutHiveRepositoryProvider);
  // Only the layout of the machine matters: e.g. renaming the machine must not reload its dashboard
  final (canUseLayouts, layoutUuid) = await (
    ref.watch(canUseProFeaturesAsyncProvider(machineUUID).future),
    ref.watch(machineProvider(machineUUID).selectAsync((machine) => machine?.dashboardLayout)),
  ).wait;

  if (!canUseLayouts || layoutUuid == null) return service.defaultDashboardLayout();

  // The layout can be gone, e.g. if it was removed while another machine still used it
  return await repository.read(id: layoutUuid) ?? service.defaultDashboardLayout();
}

@Riverpod(keepAlive: true)
DashboardLayoutService dashboardLayoutService(Ref ref) => DashboardLayoutService(ref);

/// Local implementation of the layout storage: layouts are kept on the device and assigned to machines by their uuid.
class DashboardLayoutService {
  DashboardLayoutService(this._ref);

  final Ref _ref;

  DashboardLayoutRepository get _repository => _ref.read(dashboardLayoutHiveRepositoryProvider);

  /// The default layout, without the cards that are not part of the public build.
  DashboardLayout defaultDashboardLayout() => DashboardLayout.create(
    name: 'Default',
    tabs: [
      _tab('General', 'nozzle', const [
        DashboardComponentType.machineStatus,
        DashboardComponentType.temperatureSensorPreset,
        DashboardComponentType.afc,
        DashboardComponentType.spoolman,
        DashboardComponentType.webcam,
        DashboardComponentType.gcodePreview,
        DashboardComponentType.controlXYZ,
        DashboardComponentType.zOffset,
      ]),
      _tab('Control', 'sliders', const [
        DashboardComponentType.macroGroup,
        DashboardComponentType.controlExtruder,
        DashboardComponentType.fans,
        DashboardComponentType.pins,
        DashboardComponentType.powerApi,
        DashboardComponentType.gcodeConsole,
        DashboardComponentType.groupedSliders,
        DashboardComponentType.bedMesh,
      ]),
    ],
  );

  DashboardLayout emptyDashboardLayout() =>
      DashboardLayout.create(name: 'Empty', tabs: [emptyDashboardTab('nozzle'), emptyDashboardTab('sliders')]);

  DashboardTab emptyDashboardTab([String icon = 'nozzle']) =>
      DashboardTab.create(name: 'Empty', icon: icon, components: []);

  /// Reads a layout that was exported as JSON. It gets a new identity, as the exported one can still exist here.
  DashboardLayout importFromJson(Map<String, dynamic> json) {
    final layout = DashboardLayout.fromJson(json).copyWith(uuid: const Uuid().v4(), created: null, lastModified: null);
    validateLayout(layout, true);
    return layout;
  }

  /// Stores the [layout] and makes it the layout of the machine.
  Future<void> saveDashboardLayoutForMachine(String machineUUID, DashboardLayout layout) async {
    final machineService = _ref.read(machineServiceProvider);
    final machine = await machineService.fetchMachine(machineUUID);
    if (machine == null) throw MobilerakerException('Machine $machineUUID does not exist');

    validateLayout(layout, true);
    await persistLayout(layout);
    await machineService.updateMachine(machine.copyWith(dashboardLayout: layout.uuid));
    // The machine keeps its layout uuid if only the layout's content changed
    _ref.invalidate(dashboardLayoutForMachineProvider(machineUUID));
  }

  Future<List<DashboardLayout>> availableLayouts() => _repository.all();

  /// Stores the [layout]: creates it, or replaces the one stored with its uuid.
  Future<void> persistLayout(DashboardLayout layout) async {
    final now = DateTime.now();
    final stored = await _repository.read(id: layout.uuid);
    if (stored == null) {
      await _repository.create(layout.copyWith(created: now, lastModified: now));
    } else {
      await _repository.update(layout.copyWith(created: stored.created ?? now, lastModified: now));
    }
  }

  /// Removes the [layout]. Machines that use it fall back to the default layout.
  Future<void> removeLayout(DashboardLayout layout) async {
    // E.g. the current layout of a machine that was never saved
    if (await _repository.read(id: layout.uuid) == null) return;

    await _repository.delete(layout.uuid);
    _ref.invalidate(dashboardLayoutForMachineProvider);
  }

  /// A layout needs at least one card. Empty pages are fine as long as another page has cards.
  bool validateLayout(DashboardLayout layout, [bool throwIfError = false]) {
    final isValid = layout.tabs.any((tab) => tab.components.isNotEmpty);
    if (!isValid && throwIfError) throw const MobilerakerException('The dashboard layout has no cards');
    return isValid;
  }

  static DashboardTab _tab(String name, String icon, List<DashboardComponentType> types) => DashboardTab.create(
    name: name,
    icon: icon,
    components: [for (final type in types) DashboardComponent.create(type: type)],
  );
}
