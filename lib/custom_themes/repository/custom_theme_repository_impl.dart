/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:hive_ce/hive.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/model/custom_theme_pack.dart';
import 'custom_theme_repository.dart';

part 'custom_theme_repository_impl.g.dart';

/// The box is opened by the app on startup.
const customThemePacksBoxName = 'custom_theme_packs';

@Riverpod(keepAlive: true)
CustomThemeRepository customThemeRepository(Ref ref) => const CustomThemeRepositoryImpl();

/// Local implementation: the theme packs are kept on the device.
class CustomThemeRepositoryImpl implements CustomThemeRepository {
  const CustomThemeRepositoryImpl();

  Box<CustomThemePack>? get _box =>
      Hive.isBoxOpen(customThemePacksBoxName) ? Hive.box<CustomThemePack>(customThemePacksBoxName) : null;

  /// The stored packs. Their order only changes when a pack is added or removed, not when one is edited: the app
  /// remembers the selected theme by its position.
  List<CustomThemePack> get current => _box?.values.toList(growable: false) ?? const [];

  @override
  Stream<List<CustomThemePack>> watchAll() {
    late final StreamController<List<CustomThemePack>> controller;
    StreamSubscription<BoxEvent>? subscription;
    controller = StreamController<List<CustomThemePack>>(
      onListen: () {
        // Listen before the first value is emitted, so no change in between is missed
        subscription = _box?.watch().listen((_) => controller.add(current));
        controller.add(current);
      },
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<List<CustomThemePack>> findAll() async => current;

  /// Stores the [pack]. It replaces the pack with the same uuid.
  @override
  Future<void> save(CustomThemePack pack) async => _requireBox().put(pack.uuid, pack);

  @override
  Future<void> delete(String uuid) async => _requireBox().delete(uuid);

  Box<CustomThemePack> _requireBox() => _box ?? (throw StateError('The box $customThemePacksBoxName is not open'));
}
