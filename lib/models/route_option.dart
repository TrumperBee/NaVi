import 'active_journey.dart';
import 'travel_mode.dart';

/// One post-destination-pick alternative shown in the travel-mode selector.
///
/// The journey is the single source of truth: time, distance, approximate flag
/// and fare are all derived from it so the chip and the sheet can never disagree.
class RouteOption {
  final TravelMode mode;
  final ActiveJourney journey;

  const RouteOption({
    required this.mode,
    required this.journey,
  });

  String get label => mode.label;
  double get distanceMeters => journey.totalDistanceMeters;
  Duration get duration => journey.totalEstimatedDuration;
  bool get isApproximate => journey.hasApproximateSegment;

  /// Fares are Matatu-only. Walk and Car options never carry a KSh value.
  int get fareKsh =>
      mode == TravelMode.matatu ? journey.fareTotalKsh : 0;
}
