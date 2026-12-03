# GPS / Live Location Audit

**Date:** 2026-12-02
**Scope:** read-only investigation of why the live dot jumps around while stationary and why the accuracy circle is very large.
**Reported symptom:** the dot jumps around while stationary; the accuracy circle is very large.
**Constraint:** no application code was changed. Only this document is written.

---

## 1. Executive summary

- The live stream asks the platform for **best/medium accuracy** and a **5 m distance filter**, but requests **no explicit time interval**, so fix frequency is platform-determined.
- Incoming horizontal accuracy (`position.accuracy`) is **read and stored** by `LiveLocationService`, but it is **never used to filter or freeze** a fix. The `GpsJitterFilter` only checks 2-D distance (< 5 m), ignoring accuracy entirely.
- A stationary device with poor accuracy can therefore emit fixes that jump more than 5 m, pass the jitter filter, and repaint the dot — matching the "jumps around while stationary" report.
- The dot/ring are drawn by Mapbox's **native location component** (configured in `mapbox_map_manager.dart`). A separate **manual circle annotation** (`addUserLocationCircle`) also exists and is still called from `main_map_screen.dart`, so both paths exist in code; `home_screen.dart` claims to rely solely on the native component.
- On each accepted GPS fix, `_updateNavigationCamera()` runs, but a 12 m throttle means the camera only actually moves when the user has moved ≥ 12 m (or on `force`). The jitter filter, proximity check, instruction rebuild, and `notifyListeners()` run on every accepted fix.
- Recommended rule: reject a fix whose accuracy is worse than a threshold unless the move exceeds that accuracy, and freeze the puck when speed is near zero. This would touch `gps_jitter_filter.dart`, `active_journey_viewmodel.dart`, `location_service.dart`, `navigation_provider.dart`, `mapbox_map_manager.dart`, and the jitter-filter test.

---

## 2. Location settings used (accuracy, distanceFilter, update interval)

### `lib/services/location_service.dart` — the stream used by Active Navigation

`LocationService.startLiveTracking()` (line 136):

```dart
Stream<Position> startLiveTracking({
  double distanceFilter = 5, // Update every 5 meters
  LocationAccuracy? accuracy,
}) {
  return Geolocator.getPositionStream(
    locationSettings: LocationSettings(
      accuracy: accuracy ?? _accuracy,
      distanceFilter: distanceFilter.toInt(),
    ),
  );
}
```

- **Accuracy:** `LocationAccuracy.bestForNavigation` when `_highAccuracy == true` (default), else `LocationAccuracy.medium`. Toggled via `NavigationProvider.setRoutingPreferences(highAccuracyMode:)` → `LocationService.setHighAccuracy()`.
- **Distance filter:** `5` meters by default; callers pass `GpsJitterFilter.defaultMinimumDistanceMeters` (also 5).
- **Update interval:** **none requested.** `LocationSettings` supports `timeInterval` on Android, but it is not set here, so the platform decides fix cadence.

`LocationService.getCurrentPosition()` (line 49) uses `desiredAccuracy: _accuracy` for one-shot reads; no distance filter or interval applies to one-shot reads.

### `lib/providers/navigation_provider.dart` — a second, parallel stream

`_startLiveTracking()` (line 167) calls the same `LocationService().startLiveTracking(distanceFilter: GpsJitterFilter.defaultMinimumDistanceMeters)` (5 m), then filters through its own `GpsJitterFilter` instance before updating `_currentPosition` and `_startPoint`. This is the pre-trip / start-point stream, separate from the Active Navigation view model stream.

### `lib/services/location/live_location_service.dart` — a third, independent tracker

`LiveLocationService._setTrackingMode()` (line 146) builds its own `LocationSettings` with per-mode params:

| TrackingMode | Accuracy | DistanceFilter |
| --- | --- | --- |
| `highAccuracy` | `bestForNavigation` | `3` m |
| `mediumPower` | `high` | `10` m |
| `lowPower` | `medium` | `25` m |
| `idle` | `low` | `50` m |

`adaptTrackingMode()` (line 171) switches modes based on **speed only** (`> 3.33` m/s → high, `> 1.67` → medium, else low). Accuracy is stored in `LocationSample.accuracy` (line 195) but never used to gate acceptance.

> Note: `LiveLocationService` appears to be a separate/incomplete tracking path. Active Navigation's live stream is driven by `ActiveJourneyViewModel._startPositionTracking()` → `LocationService.startLiveTracking()`, not by `LiveLocationService`.

---

## 3. Is horizontal accuracy read or used? Does the 5 m jitter filter consider accuracy?

### Accuracy is read, but not used to filter

- `live_location_service.dart` line 195: `accuracy: position.accuracy` — read into `LocationSample.accuracy`.
- `LocationSample` (line 7-23) exposes `accuracy`, `speed`, `heading`.
- Derived booleans `isWalking` / `isStationary` / `isInVehicle` (lines 72-74) use **speed only**, not accuracy.
- `adaptTrackingMode()` (line 171) uses **speed only**, not accuracy.

### The 5 m jitter filter does NOT consider accuracy

`lib/services/gps_jitter_filter.dart` `shouldAccept()` (line 36):

```dart
bool shouldAccept(LatLng candidate) {
  final last = _lastAccepted;
  if (last == null) { seed(candidate); return true; }
  if (DistanceCalculator.distanceMeters(last, candidate) < minimumDistanceMeters) {
    return false;   // < 5 m → jitter, drop
  }
  seed(candidate);
  return true;
}
```

Only 2-D distance is checked. `position.accuracy` is never passed in and never consulted. A stationary fix with, say, 40 m horizontal accuracy that happens to jump 6 m is accepted and moves the dot.

**Root cause of the jump:** poor-accuracy stationary fixes can exceed the 5 m distance threshold, pass `shouldAccept`, and repaint the puck/route. There is no accuracy-based rejection and no speed-based freeze.

---

## 4. Who draws the dot and the accuracy ring — native component, manual marker, or both?

### Native Mapbox location component (active path)

`lib/features/map/mapbox_map_manager.dart`:

- `enableLocation()` (line 186) → `_configureDefaultLocation()` (line 221) or `_configureNavigationLocation()` (line 245).
- Both call `_mapboxMap!.location.updateSettings(LocationComponentSettings(...))` with:
  - `enabled: true`, `pulsingEnabled: true`, `showAccuracyRing: true`
  - `accuracyRingColor` / `pulsingColor` = signal blue with fill/border opacity
  - `puckBearingEnabled: true`, `puckBearing: PuckBearing.HEADING`
  - Navigation: a custom 20 dp dot + bearing arrow image (`LocationPuck2D`).

This is **Mapbox's native location component**: it draws the dot/puck and the accuracy ring natively, rotated by heading. `home_screen.dart` lines 853-855 confirm: "no manual user-location circle here anymore — the native Mapbox location component ... now provides the live position indicator."

### Manual circle annotation (secondary path, still present)

`lib/features/map/mapbox_map_manager.dart` line 656: `addUserLocationCircle(LatLng point)` builds a `CircleAnnotationOptions` (fill + stroke in `RouteMarkerStyle.gpsPuck`). `lib/features/map/mapbox_layers.dart` line 65 wraps it as `addUserLocationCircle`. `lib/screens/main_map_screen.dart` line 234 calls `MapboxLayers.addUserLocationCircle(...)`.

So **both paths exist in code**:
- Native component → used by the Active Navigation / home-screen live path.
- Manual circle annotation → still wired into `main_map_screen.dart`.

It is not proven from source alone whether both are simultaneously visible on a given screen, but the manual circle path is not removed.

**Accuracy circle size:** The ring radius is driven by the platform's reported horizontal accuracy (`position.accuracy`) via the native location component. A large accuracy value (poor fix) directly produces a large ring — consistent with the "accuracy circle is very large" report.

---

## 5. Which camera updates run on each GPS fix and how often

### Active Navigation (`lib/viewmodels/active_journey_viewmodel.dart`)

`_onPositionUpdate(Position position)` (line 187) runs on **every streamed fix that passes the jitter filter**:

1. `_positionFilter.shouldAccept(latLng)` — drops sub-5 m moves.
2. `_activeJourney!.updatePosition(latLng)`.
3. `_polylineRenderer.updateCurrentSegment(...)` — rebuilds the blue line from the new position forward.
4. `_updateNavigationCamera()` — **runs on every accepted fix**, but is internally throttled:
   - Returns early (no camera move) when `!force` and the last camera target is within **12 m** and the riding mode is unchanged (`_updateNavigationCamera`, lines 347-352).
   - Otherwise calls `_mapManager.followJourney(...)` → `easeToNavigationCamera(...)` with `durationMs = 450` (a 0.45 s ease), north-up, bottom-heavy padding, framing the user + next 300 m.
   - Retries every 120 ms via `_scheduleNavigationCameraRetry()` while the map is not ready.
5. `unawaited(_maybeReroute(latLng))` — for walk/car segments only; has its own **15 s cooldown** (`_rerouteCooldown`).
6. `_proximityService.checkProximity(latLng)`.
7. `_checkSegmentTransition()` — may speak a TTS instruction on segment change.
8. Regenerates instruction text and `notifyListeners()` on **every accepted fix** (so HUD metrics update even if the camera doesn't move).

So the camera does **not** move on every fix: it is gated by the 12 m threshold. But the route line, proximity checks, HUD, and listener notifications do run on every accepted fix.

### Pre-trip / start-point stream (`lib/providers/navigation_provider.dart`)

`_startLiveTracking()` (line 167) runs on every accepted fix: reverse-geocodes the street name (async), updates `_currentPosition` / `_startPoint`, calls `_checkProgress(position)`, and `notifyListeners()`. No camera update is mentioned in this path.

---

## 6. Recommended rule and files it would touch

### Suggested rule

> Ignore a fix when its horizontal accuracy is worse than a threshold (e.g. 25–50 m) **unless** the move from the last accepted fix exceeds that accuracy (i.e. the move is larger than the uncertainty, so it is likely real movement). Separately, freeze the puck / suppress route-line updates when speed is near zero (e.g. `< 0.5 m/s`), since a stationary device should not repaint even if accuracy-driven jitter crosses the distance threshold.

This combines:
- **Accuracy gating:** reject low-confidence fixes unless the displacement justifies them.
- **Speed-based freeze:** near-zero speed ⇒ treat as stationary; hold the last accepted position and do not move the marker or rebuild the line.

### Files it would touch

| File | What would change |
| --- | --- |
| `lib/services/gps_jitter_filter.dart` | Accept `position.accuracy` in `shouldAccept()` (or add a separate accuracy-aware gate); add speed-based `shouldFreeze(speed)`; keep existing distance logic. |
| `lib/viewmodels/active_journey_viewmodel.dart` | Pass `position.accuracy` and `position.speed` into the filter; on freeze, skip `updatePosition` / polyline rebuild / camera update but still notify HUD as needed. |
| `lib/services/location_service.dart` | Optionally expose an accuracy-threshold constant / default; ensure `position.accuracy` is available to callers (it already is via `Position`). |
| `lib/providers/navigation_provider.dart` | Its parallel `GpsJitterFilter` instance and stream listener would need the same accuracy/speed gating for consistency. |
| `lib/features/map/mapbox_map_manager.dart` | No change strictly required (native puck follows the stream); if freezing is implemented by withholding location updates, the native component stays correct. |
| `test/services/gps_jitter_filter_test.dart` | Add tests for accuracy-threshold rejection and speed-based freeze (existing test file covers distance-only behavior). |

### What was not proven

- Whether `LiveLocationService` is wired into any live UI at runtime; Active Navigation uses `LocationService` instead.
- Whether the native component and the manual `addUserLocationCircle` are both visible simultaneously on any screen; source shows both paths exist but `home_screen.dart` claims the manual circle is removed.
- The actual on-device accuracy values and fix cadence (no device was attached; no `adb logcat` captured).
- Whether the large accuracy circle is caused by a single poor fix or by the platform reporting low confidence consistently.

---

## 7. Summary of root causes

| Symptom | Likely cause |
| --- | --- |
| Dot jumps while stationary | Poor-accuracy stationary fixes jump > 5 m; `GpsJitterFilter` only checks distance, ignores `position.accuracy`; no speed-based freeze. |
| Large accuracy circle | Native Mapbox location component sizes the ring from `position.accuracy`; poor fix ⇒ large ring. |
| Camera chasing | Throttled at 12 m, so it does not move on every fix, but route line / HUD / notifications update on every accepted fix. |
