/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:io';

import 'package:common/ui/theme/theme_pack.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/model/custom_theme_config.dart';
import '../data/model/custom_theme_pack.dart';
import '../repository/custom_theme_repository_impl.dart';

part 'custom_theme_service.g.dart';

// [CustomThemeConfig.surfaceModeIndex] is an index into this list. The order matches the labels of the theme editor
// (surface_mode_0 to surface_mode_4) and must not change, as the index is stored.
const _kSurfaceModes = [
  FlexSurfaceMode.level,
  FlexSurfaceMode.levelSurfacesLowScaffold,
  FlexSurfaceMode.highScaffoldLevelSurface,
  FlexSurfaceMode.highSurfaceLowScaffold,
  FlexSurfaceMode.highScaffoldLowSurface,
];

// [CustomThemeConfig.appBarStyleIndex] is an index into this list. The order matches the labels of the theme editor
// (app_bar_style_0 to app_bar_style_4) and must not change, as the index is stored.
const _kAppBarStyles = [
  FlexAppBarStyle.surface,
  FlexAppBarStyle.primary,
  FlexAppBarStyle.material,
  FlexAppBarStyle.background,
  FlexAppBarStyle.scaffoldBackground,
];

@riverpod
Stream<List<CustomThemePack>> customThemePacks(Ref ref) => ref.watch(customThemeRepositoryProvider).watchAll();

/// The custom packs as themes of the app, in the order of [customThemePacks].
@riverpod
List<ThemePack> customThemePacksAsThemePack(Ref ref) {
  final repository = ref.watch(customThemeRepositoryProvider);
  // The app picks its theme by position as soon as it starts, before the stream has its first value: read the stored
  // packs directly until then
  final packs =
      ref.watch(customThemePacksProvider).value ??
      (repository is CustomThemeRepositoryImpl ? repository.current : const <CustomThemePack>[]);

  return [for (final pack in packs) buildThemePack(pack)];
}

/// Builds the themes of the app from the [pack]. The dark theme is only built if the pack has a dark config.
ThemePack buildThemePack(CustomThemePack pack) {
  return ThemePack(
    name: pack.name,
    lightTheme: _buildTheme(pack.lightConfig, Brightness.light),
    darkTheme: pack.darkConfig != null ? _buildTheme(pack.darkConfig!, Brightness.dark) : null,
    brandingIcon: _logo(pack.logoPath),
    brandingIconDark: _logo(pack.logoDarkPath),
  );
}

ThemeData _buildTheme(CustomThemeConfig config, Brightness brightness) {
  final isLight = brightness == Brightness.light;
  final m3 = config.useMaterial3;
  Color? color(int? value) => value == null ? null : Color(value);

  // Colors that are not set are derived from the primary color
  final colors = FlexSchemeColor.from(
    primary: Color(config.primaryColor),
    secondary: color(config.secondaryColor),
    tertiary: color(config.tertiaryColor),
    brightness: brightness,
  );

  // The editor only offers the color spread, blend, surface mode and app bar style for Material 3. Without it, the
  // colors that were picked are used as they are: 7 is primary, secondary and tertiary, 2 is primary and secondary.
  final usedColors = m3
      ? config.usedColors.clamp(1, 7)
      : config.tertiaryColor != null
      ? 7
      : config.secondaryColor != null
      ? 2
      : 1;
  final surfaceMode = m3
      ? _kSurfaceModes[config.surfaceModeIndex.clamp(0, _kSurfaceModes.length - 1)]
      : FlexSurfaceMode.level;
  final blendLevel = m3 ? config.blendLevel.clamp(0, 40) : 0;
  // A custom app bar color wins over the style
  final appBarStyle = m3 && config.appBarColor == null
      ? _kAppBarStyles[config.appBarStyleIndex.clamp(0, _kAppBarStyles.length - 1)]
      : null;
  final fontFamily = _fontFamily(config.fontFamily);

  final theme = isLight
      ? FlexThemeData.light(
          colors: colors,
          usedColors: usedColors,
          surfaceMode: surfaceMode,
          blendLevel: blendLevel,
          appBarStyle: appBarStyle,
          surface: color(config.surfaceColor),
          onSurface: color(config.onSurfaceColor),
          appBarBackground: color(config.appBarColor),
          lightIsWhite: m3 && config.lightIsWhite,
          visualDensity: FlexColorScheme.comfortablePlatformDensity,
          useMaterial3: m3,
          fontFamily: fontFamily,
        )
      : FlexThemeData.dark(
          colors: colors,
          usedColors: usedColors,
          surfaceMode: surfaceMode,
          blendLevel: blendLevel,
          appBarStyle: appBarStyle,
          surface: color(config.surfaceColor),
          onSurface: color(config.onSurfaceColor),
          appBarBackground: color(config.appBarColor),
          darkIsTrueBlack: m3 && config.darkIsTrueBlack,
          visualDensity: FlexColorScheme.comfortablePlatformDensity,
          useMaterial3: m3,
          fontFamily: fontFamily,
        );

  // The same adjustments the built-in themes of the app make, so a custom theme behaves like them
  final onBar = isLight ? SchemeColor.onPrimary : SchemeColor.onSurface;
  return theme.copyWith(
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.all(8),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(5.0))),
      ),
    ),
    bottomNavigationBarTheme: FlexSubThemes.bottomNavigationBarTheme(
      colorScheme: theme.colorScheme,
      selectedLabelSchemeColor: onBar,
      unselectedLabelSchemeColor: onBar,
      selectedIconSchemeColor: onBar,
      unselectedIconSchemeColor: onBar,
      backgroundSchemeColor: isLight ? SchemeColor.primary : SchemeColor.surfaceContainer,
      showSelectedLabels: false,
      showUnselectedLabels: false,
    ),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(filled: false),
    cardTheme: theme.cardTheme.copyWith(elevation: 3),
    bottomSheetTheme: theme.bottomSheetTheme.copyWith(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14.0))),
      constraints: const BoxConstraints(maxWidth: 640),
    ),
    // The app reads its success, warning and danger colors from this extension
    extensions: [isLight ? CustomColors.light : CustomColors.dark],
  );
}

/// The theme font family of a Google font, null for the default font or a font the app does not know.
String? _fontFamily(String? googleFont) {
  if (googleFont == null || googleFont.isEmpty) return null;
  try {
    return GoogleFonts.getFont(googleFont).fontFamily;
  } catch (_) {
    return null;
  }
}

/// The logo stored at [path], null if there is none (anymore).
ImageProvider? _logo(String? path) {
  if (path == null || path.isEmpty) return null;
  final file = File(path);
  return file.existsSync() ? FileImage(file) : null;
}

class CustomThemeService {
  const CustomThemeService(this._ref);

  final Ref _ref;

  Future<void> save(CustomThemePack pack) => _ref.read(customThemeRepositoryProvider).save(pack);

  Future<void> delete(CustomThemePack pack) => _ref.read(customThemeRepositoryProvider).delete(pack.uuid);
}

@Riverpod(keepAlive: true)
CustomThemeService customThemeService(Ref ref) => CustomThemeService(ref);
