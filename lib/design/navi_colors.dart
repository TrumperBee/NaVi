import 'package:flutter/material.dart';

/// Central color palette for the NaVi design system.
///
/// Rules:
/// - `psvYellow` is the one bold accent, reserved for route badges.
/// - `signalBlue` is reserved exclusively for GPS/location elements.
///
/// The palette carries explicit light and dark token sets. Call sites that
/// live on a themed surface (custom sheets, cards, painted text) should pass
/// the ambient brightness from `Theme.of(context).brightness` into the
/// `canvas`/`surface`/`textPrimary`/`textSecondary` helpers; brand tokens
/// (`psvYellow`, `transitGreen`, `signalBlue`, `alertAmber`) are the same in
/// both themes and must never be darkened or inverted.
class NaviColors {
  const NaviColors._();

  // ==================== BRAND TOKENS (theme-independent) ====================

  /// Primary text, hero card background.
  static const ink = Color(0xFF12161C);

  /// Route badges — the one bold accent.
  static const psvYellow = Color(0xFFFFC627);

  /// Primary CTA only. Also the confirmed-trip departure marker fill.
  static const transitGreen = Color(0xFF00875A);

  /// Destination pin outline (mock-up spec: #C62828). Kept here so map
  /// annotations and the Route Preview theme share one red token.
  static const destinationPin = Color(0xFFC62828);

  /// GPS dot / live tracking only.
  static const signalBlue = Color(0xFF1A73E8);

  /// Route line, light mode. Pinned by the route-style spec to the same blue
  /// as the GPS puck, but named separately so the "signalBlue is for GPS"
  /// rule above stays explicit at every call site.
  static const routeBlue = Color(0xFF1A73E8);

  /// Route line, dark mode. Spec token: lifted over the night map.
  static const routeBlueDark = Color(0xFF4D94FF);

  /// Route casing under every route stroke. White so the blue (walk) or
  /// emerald (ride) stroke always has a clean outline on the day map.
  static const routeCasingLight = Color(0xFFFFFFFF);

  /// Dark-mode route casing. White in both themes: the night map is dark
  /// enough that a white outline reads as a deliberate casing, and it keeps
  /// the lifted `#4D94FF` walk stroke legible.
  static const routeCasingDark = Color(0xFFFFFFFF);

  /// Travelled path during active navigation: a dimmed grey behind the user.
  static const traveledRoute = Color(0xFF9E9E9E);

  /// Legacy/default route blue for map layers that don't resolve theme.
  static const routeBlueDefault = routeBlue;

  /// Proximity alerts.
  static const alertAmber = Color(0xFFF59E0B);

  // ==================== LIGHT THEME ====================

  /// Background, warm off-white.
  static const canvasLight = Color(0xFFF6F4EF);

  /// Surface cards / sheets.
  static const surfaceLight = Color(0xFFFFFFFF);

  /// Primary text.
  static const textPrimaryLight = Color(0xFF12161C);

  /// Secondary/caption text.
  ///
  /// Kept at 5.4:1 on `canvasLight` (not the spec's #6B7280 at 4.38:1) so
  /// small secondary copy meets WCAG AA (4.5:1).
  static const textSecondaryLight = Color(0xFF5D6570);

  /// Hairline dividers.
  static const divider = Color(0xFFE5E1D8);

  // ==================== DARK THEME ====================

  /// Background.
  static const canvasDark = Color(0xFF121212);

  /// Surface cards / sheets.
  static const surfaceDark = Color(0xFF1E1E1E);

  /// Primary text.
  static const textPrimaryDark = Color(0xFFF9FAFB);

  /// Secondary/caption text.
  ///
  /// Lifted from #B0B3B8 to keep small bracketed copy (e.g. "(849 m)") above
  /// 4.5:1 on the #1E1E1E dark surface.
  static const textSecondaryDark = Color(0xFFAEB5BF);

  /// Hairline dividers.
  static const dividerDark = Color(0xFF3A3D40);

  // ==================== THEME HELPERS ====================

  /// Secondary text, still the legacy AA-compliant alias.
  static const muted = textSecondaryLight;

  /// Background.
  static Color canvas(bool isDark) => isDark ? canvasDark : canvasLight;

  /// Surface for cards and sheets.
  static Color surface(bool isDark) => isDark ? surfaceDark : surfaceLight;

  /// Primary text.
  static Color textPrimary(bool isDark) =>
      isDark ? textPrimaryDark : textPrimaryLight;

  /// Secondary/caption text.
  static Color textSecondary(bool isDark) =>
      isDark ? textSecondaryDark : textSecondaryLight;

  /// Hairline dividers.
  static Color dividerC(bool isDark) => isDark ? dividerDark : divider;
}
