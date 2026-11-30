import 'package:flutter/foundation.dart';

/// One shared one-shot report for a missing Mapbox token.
///
/// The walking and driving directions services can both be asked for a route
/// during one preview build. Without a shared flag the same exact warning would
/// be printed twice for a single missing token, which is noisy and makes the
/// "logged once" contract impossible to reason about.
class MapboxTokenDiagnostics {
  static bool _missingTokenLogged = false;

  static bool get missingTokenLogged => _missingTokenLogged;

  static void reset() => _missingTokenLogged = false;

  static void logMissingTokenOnce() {
    if (_missingTokenLogged) return;
    _missingTokenLogged = true;
    // ignore: avoid_print
    debugPrint('MAPBOX_TOKEN missing');
  }
}
