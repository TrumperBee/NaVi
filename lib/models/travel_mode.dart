/// The three ways a rider can ask to complete a trip.
///
/// Matatu is the transit default and the only mode with a fare. Walk and Car
/// are direct point-to-point alternatives resolved against Mapbox road geometry.
enum TravelMode { matatu, walk, car }

extension TravelModeX on TravelMode {
  String get label => switch (this) {
        TravelMode.matatu => 'Matatu',
        TravelMode.walk => 'Walk',
        TravelMode.car => 'Car',
      };

  /// Persisted form. Kept lower-case and stable across app versions.
  String get storageName => name;

  /// Reads both the new values and the legacy setting values so an existing
  /// `default_navigation_mode` preference never resolves to a broken mode.
  static TravelMode fromStorage(String? value) => switch (value) {
        'walk' || 'walking' => TravelMode.walk,
        'car' || 'driving' => TravelMode.car,
        _ => TravelMode.matatu,
      };
}
