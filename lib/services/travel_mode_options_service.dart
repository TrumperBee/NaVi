import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../models/active_journey.dart';
import '../models/route_option.dart';
import '../models/search_result.dart';
import '../models/travel_mode.dart';
import 'journey_planner_service.dart';

/// Builds the three post-destination-pick alternatives from one fixed origin.
///
/// This service is deliberately thin: the stage graph still owns Matatu, the
/// walking Directions profile owns every pedestrian leg / the Walk option, and
/// the driving Directions profile owns Car. It only packages the already-built
/// [ActiveJourney]s so the selector can show time and distance without inventing
/// a second source of truth.
class TravelModeOptionsService {
  static Future<Map<TravelMode, RouteOption>> buildAll({
    required LatLng origin,
    required SearchResult destination,
    bool preferWalkingPaths = false,
    bool avoidBusyJunctions = false,
  }) async {
    final results = await Future.wait(
      TravelMode.values.map((mode) async {
        try {
          final journey = await JourneyPlannerService.build(
            origin: origin,
            destination: destination,
            mode: mode,
            preferWalkingPaths: preferWalkingPaths,
            avoidBusyJunctions: avoidBusyJunctions,
          );
          return MapEntry(mode, RouteOption(mode: mode, journey: journey));
        } catch (e) {
          // One unavailable mode must not erase the other two chips. The
          // selected mode's own failure is surfaced by the preview error state.
          debugPrint('[MODE] $mode route build failed: $e');
          return null;
        }
      }),
    );

    return {
      for (final result in results)
        if (result != null) result.key: result.value,
    };
  }
}
