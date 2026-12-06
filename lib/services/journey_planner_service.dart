import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../models/active_journey.dart';
import '../models/search_result.dart';
import '../models/travel_mode.dart';
import '../utils/geo_utils.dart';
import 'gtfs_planner.dart';
import 'route_builder_service.dart';
import 'transit_graph.dart';

/// Entry point used by the screens/view-models to build a journey.
///
/// Matatu journeys go through [GtfsPlanner] when [useGtfsPlanner] is on and the
/// stage graph is installed. Anything the planner cannot handle (Walk, Car, the
/// busy-junction preference, a short "prefer walking paths" trip) keeps using
/// [RouteBuilderService], and so does a planner that throws — the corridor
/// planner is always the fallback, never a second concurrent source of truth.
class JourneyPlannerService {
  JourneyPlannerService._();

  /// `useGtfsPlanner` setting (default true). Written by [SettingsService] so
  /// the planner switch persists without adding a settings-screen row.
  static bool useGtfsPlanner = true;

  static Future<ActiveJourney> build({
    required LatLng origin,
    required SearchResult destination,
    TravelMode mode = TravelMode.matatu,
    bool preferWalkingPaths = false,
    bool avoidBusyJunctions = false,
  }) async {
    final graph = TransitGraph.instance;
    final shortWalkPreferred = preferWalkingPaths &&
        haversineDistance(
              origin.latitude,
              origin.longitude,
              destination.lat,
              destination.lng,
            ) <=
            RouteBuilderService.kWalkPreferredDistanceMeters;

    if (mode != TravelMode.matatu ||
        !useGtfsPlanner ||
        graph == null ||
        avoidBusyJunctions ||
        shortWalkPreferred) {
      return RouteBuilderService.build(
        origin: origin,
        destination: destination,
        mode: mode,
        preferWalkingPaths: preferWalkingPaths,
        avoidBusyJunctions: avoidBusyJunctions,
      );
    }

    try {
      final plan = GtfsPlanner.plan(
        origin: origin,
        destination: LatLng(destination.lat, destination.lng),
        destinationLabel: destination.resolvedLabel,
        graph: graph,
      );
      if (plan.journeys.isEmpty) {
        throw StateError('GTFS planner returned no journey');
      }
      final journey = plan.journeys.first;
      debugPrint(
        '[PLANNER] ${journey.label}: '
        '${journey.totalDuration.inMinutes} min, '
        '${plan.journeys.length} alternative(s)',
      );
      if (!plan.hasTransit && plan.message != null) {
        debugPrint('[PLANNER] ${plan.message}');
      }
      return ActiveJourney(segments: journey.segments);
    } catch (error) {
      debugPrint(
        '[PLANNER] GTFS planner failed ($error); '
        'falling back to the corridor planner',
      );
      return RouteBuilderService.build(
        origin: origin,
        destination: destination,
        mode: mode,
        preferWalkingPaths: preferWalkingPaths,
        avoidBusyJunctions: avoidBusyJunctions,
      );
    }
  }
}
