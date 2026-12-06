import 'package:latlong2/latlong.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:navi_app/features/map/mapbox_map_manager.dart';
import 'package:test/test.dart';

class _TestMapboxMapManager extends MapboxMapManager {
  int easeCalls = 0;

  @override
  Future<bool> easeToNavigationCamera(
    LatLng user, {
    required List<LatLng> ahead,
    required bool riding,
    required int durationMs,
  }) async {
    easeCalls++;
    debugNavigationCameraApplyCount++;
    return true;
  }
}

void main() {
  group('active navigation camera', () {
    test('bottom-heavy inset leaves the route ahead in the upper viewport', () {
      final padding = MapboxMapManager.navigationPadding(
        Size(width: 412, height: 915),
      );

      expect(padding.bottom, 915 * 0.58);
      expect(padding.top, 915 * 0.10);
      expect(padding.left, 40);
      expect(padding.right, 40);
    });

    test('matatu legs zoom out slightly while the bearing stays north-up', () {
      final rideZoom = MapboxMapManager.navigationZoom(riding: true);
      final walkZoom = MapboxMapManager.navigationZoom(riding: false);
      expect(rideZoom, lessThan(walkZoom));
      expect(rideZoom, MapboxMapManager.navigationRideZoom);
      expect(walkZoom, MapboxMapManager.navigationWalkZoom);

      final CameraOptions options =
          MapboxMapManager.navigationBaseCameraOptions();
      expect(options.bearing, 0);
      expect(options.pitch, 0);
    });

    test('followJourney stores pending camera and replays once ready', () async {
      final manager = _TestMapboxMapManager();
      manager.debugConfigureForTest(ready: false, activeNavigation: true);

      final ok = await manager.followJourney(
        const LatLng(-1.2, 36.8),
        ahead: const [LatLng(-1.21, 36.81)],
      );

      expect(ok, isFalse);
      expect(manager.easeCalls, 0);
      expect(manager.debugHasPendingNavCamera, isTrue);

      manager.debugConfigureForTest(ready: true, activeNavigation: true);
      await manager.replayPendingNavigationCamera(1);
      await manager.replayPendingNavigationCamera(1);

      expect(manager.easeCalls, 1);
    });

    test('green departure is not drawn while active navigation is true', () async {
      final manager = MapboxMapManager();
      manager.debugConfigureForTest(ready: true, activeNavigation: true);

      await manager.addDepartureMarker(const LatLng(-1.2, 36.8));

      expect(manager.debugDepartureDrawCount, 0);
    });
  });
}
