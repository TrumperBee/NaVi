# Route Rendering Audit

**Date:** 2026-12-02
**Scope:** read-only investigation of the route line on a real phone. No application code was changed.
**Reported symptom:** the route line looks white in light mode and black in dark mode; it never looks blue.

## 1. Executive summary

The current source tree draws the route correctly:

- walking legs: `#1A73E8` by day, `#4D94FF` at night;
- ride legs: `#00875A`;
- a white casing underneath both, 4 dp wider than the stroke;
- no `lineBorder*` on route annotations.

The phone is almost certainly **not running that code**.

Two things line up with the report:

1. **The old renderer used Mapbox's `lineBorder*` properties.** A `4.0` border was applied to a `6 dp` walk line and a `7 dp` ride line. Mapbox draws `line-border-width` *inside* `line-width`, consuming width from both sides. `6 - 2*4` and `7 - 2*4` both leave no coloured fill, so only the border remains. In the build that matches the report, the border colour was white in light mode and `#12161C` in dark mode. That is exactly “white in light, black in dark, never blue”.
2. **The APK on disk predates the current fix.** Its Flutter snapshot was built at `2026-12-01 13:56`, the APK was packaged at `2026-12-02 10:35`, and the current route files were modified at `2026-12-02 11:24–11:26`. The on-disk APK cannot contain the working-tree fix. The phone may be running that build or an even older one.

The dark-mode symptom points specifically at a build from **`d630970` (2026-11-22) or earlier**, because that version still had `routeCasingDark = #12161C`. `eadd536` (2026-11-30) changed the dark casing to white, but it still used `lineBorder*`, so it would have produced a white outline in both themes, not a black one.

**Conclusion:** the primary bug is the old `lineBorder*` implementation. The current working tree already contains the correct fix, but it has not been delivered to the phone. Before investigating anything else, rebuild and reinstall the current tree with the Mapbox token, then retest.

A secondary possibility remains if the phone is actually running the current code: the route annotation could be hidden below the basemap's road layers, in which case the visible white/black line is the road fill itself (`hsl(230, 10%, 92%)` by day, `hsl(213, 9%, 19%)` at night). That is not proven. No device was attached during this audit (`adb devices` returned no devices), so the installed APK and the on-device layer order could not be inspected.

## 2. Build provenance

| Artifact | Timestamp | Meaning |
| --- | --- | --- |
| `build/app/intermediates/flutter/release/arm64-v8a/app.so` | `2026-12-01 13:56:10 +03:00` | Flutter AOT snapshot used by the release build |
| `build/app/outputs/flutter-apk/app-release.apk` | `2026-12-02 10:35:57 +03:00` | Packaged APK |
| `lib/services/polyline_renderer.dart` | `2026-12-02 11:24:25 +03:00` | Current casing-under-fill renderer |
| `lib/design/navi_colors.dart` | `2026-12-02 11:26:03 +03:00` | Current colour tokens |
| `lib/features/map/mapbox_map_manager.dart` | `2026-12-02 11:26:38 +03:00` | Current atomic replacement / order work |

The only APK present in the project is `build/app/outputs/flutter-apk/app-release.apk` (also copied under `build/app/outputs/apk/release/`). It is older than the current route-rendering edits.

The old committed implementation is visible at `HEAD`/`d630970`:

```dart
lineColor: routeColor.toARGB32(),
lineWidth: mode == SegmentMode.walk ? walkWidth : rideWidth,
lineOpacity: 1.0,
lineBorderColor: casingColor.toARGB32(),
lineBorderWidth: casingExtraWidth,
lineJoin: LineJoin.ROUND,
```

With:

```dart
static const double rideWidth = 7.0;
static const double walkWidth = 6.0;
static const double casingExtraWidth = 4.0;
```

At `d630970`:

```dart
static const routeCasingLight = Color(0xFFFFFFFF);
static const routeCasingDark  = Color(0xFF12161C);
```

That combination explains the report exactly. At `eadd536`, `routeCasingDark` became white, but `lineBorder*` was still used. A build from `eadd536` would still be outline-only, but the outline would be white at night rather than black.

## 3. Question 1: styles, traffic layers, and road layers

`lib/services/mapbox_config.dart` defines:

| Token | URL |
| --- | --- |
| `MapboxConfig.lightStyle` | `mapbox://styles/mapbox/navigation-day-v1` |
| `MapboxConfig.darkStyle` | `mapbox://styles/mapbox/navigation-night-v1` |
| `MapboxConfig.satelliteStyle` | `mapbox://styles/mapbox/satellite-streets-v12` |
| `MapboxConfig.styleForTheme(bool)` | day URL for light, night URL for dark |
| `MapboxConfig.defaultStyle` | day URL |

Both navigation styles were downloaded and inspected. Each has **118 style layers**:

- **54 line layers** draw roads, tunnels, bridges, rail, ferry, and aerialway features from `composite`, source layer `road`;
- **15 line layers** draw traffic from `mapbox-traffic`, source layer `traffic`;
- the traffic layers are visible by default (no `visibility: none`);
- the traffic layers are not route lines. They are congestion overlays drawn along road features.

### Traffic layers

All 15 traffic layers have the same structure in day and night:

- `traffic-tunnel-link-navigation`
- `traffic-tunnel-minor-navigation`
- `traffic-tunnel-street-navigation`
- `traffic-tunnel-secondary-tertiary-navigation`
- `traffic-tunnel-primary-navigation`
- `traffic-tunnel-major-link-navigation`
- `traffic-tunnel-motorway-trunk-navigation`
- `traffic-bridge-road-link-navigation`
- `traffic-bridge-road-minor-navigation`
- `traffic-bridge-road-street-navigation`
- `traffic-bridge-road-secondary-tertiary-navigation`
- `traffic-bridge-road-primary-navigation`
- `traffic-bridge-road-major-link-navigation`
- `traffic-bridge-road-motorway-trunk-case-navigation`
- `traffic-bridge-road-motorway-trunk-navigation`

Their paint uses `match` on `congestion`:

| Congestion | Day colour | Night colour |
| --- | --- | --- |
| `low` | `hsl(120, 65%, 75%)` on tunnels; `hsl(120, 70%, 60%)` on bridges | `hsl(180, 46%, 30%)` on tunnels; `hsl(180, 56%, 33%)` on bridges |
| `moderate` | orange/amber | orange/amber |
| `heavy` | red/pink | red/pink |
| `severe` | dark pink/purple | dark pink/purple |
| anything else | fully transparent | fully transparent |

So **yes**: both navigation styles show traffic, and the low-congestion colour is green by day and teal by night. The traffic line width interpolates from `0.75 px` at zoom 14 to `7 px` at zoom 18, with round caps and joins. Those overlays can visually dominate a thin route annotation, but they do not explain a white/black route line.

### Road-drawing layers

The 54 road line layers are:

**Tunnel (14)**
`tunnel-minor-case-navigation`, `tunnel-street-low-navigation`, `tunnel-street-case-navigation`, `tunnel-secondary-tertiary-case-navigation`, `tunnel-primary-case-navigation`, `tunnel-major-link-case-navigation`, `tunnel-motorway-trunk-case-navigation`, `tunnel-construction-navigation`, `tunnel-major-link-navigation`, `tunnel-minor-navigation`, `tunnel-street-navigation`, `tunnel-secondary-tertiary-navigation`, `tunnel-primary-navigation`, `tunnel-motorway-trunk-navigation`

**Ferry (2)**
`ferry`, `ferry-auto`

**Surface roads (17)**
`road-minor-case-navigation`, `road-street-low-navigation`, `road-street-case-navigation`, `road-secondary-tertiary-case-navigation`, `road-primary-case-navigation`, `road-major-link-case-navigation`, `road-motorway-trunk-case-navigation`, `road-construction-navigation`, `road-major-link-navigation`, `road-minor-navigation`, `road-street-navigation`, `road-secondary-tertiary-navigation`, `road-primary-navigation`, `road-motorway-trunk-case-low-navigation`, `road-motorway-trunk-navigation`, `road-rail`, `road-rail-tracks`

**Bridges (20)**
`bridge-minor-case-navigation`, `bridge-street-low-navigation`, `bridge-street-case-navigation`, `bridge-secondary-tertiary-case-navigation`, `bridge-primary-case-navigation`, `bridge-major-link-case-navigation`, `bridge-motorway-trunk-case-navigation`, `bridge-construction-navigation`, `bridge-major-link-navigation`, `bridge-minor-navigation`, `bridge-street-navigation`, `bridge-secondary-tertiary-navigation`, `bridge-primary-navigation`, `bridge-motorway-trunk-navigation`, `bridge-major-link-2-case-navigation`, `bridge-motorway-trunk-2-case-navigation`, `bridge-major-link-2-navigation`, `bridge-motorway-trunk-2-navigation`, `bridge-rail`, `bridge-rail-tracks`

**Other (1)**
`aerialway`

The `*-case-*` layers are the road casings/outlines. The non-case layers are the road fill. Typical paint:

| Layer | Day | Night |
| --- | --- | --- |
| `road-minor-case-navigation` | `hsl(230, 8%, 85%)` | `hsl(217, 11%, 32%)` |
| `road-minor-navigation` | `hsl(230, 10%, 92%)` | `hsl(213, 9%, 19%)` |
| `road-street-navigation` | `hsl(230, 10%, 92%)` | `hsl(213, 9%, 19%)` |
| `road-primary-navigation` | `hsl(230, 10%, 92%)` | `hsl(213, 9%, 19%)` |

The route polyline is **not** one of these style layers. It is a Mapbox annotation. The style layers and the annotation are independent; the annotation manager is assumed to sit above the road layers, but that order was not verified on a device.

## 4. Question 2: how the main line and outline are created

### Current working tree

`lib/services/polyline_renderer.dart` creates **two `PolylineAnnotationOptions` per same-mode run**:

| Annotation | `lineColor` | `lineWidth` | `lineOpacity` | `lineJoin` | `lineSortKey` |
| --- | --- | --- | --- | --- | --- |
| Casing | white (`0xFFFFFFFF`) | `strokeWidth + 4.0` | `1.0` | `LineJoin.ROUND` | `0.0` |
| Stroke | walking: `#1A73E8` / `#4D94FF`; ride: `#00875A` | walk `6.0`, ride `7.0` | `1.0` | `LineJoin.ROUND` | `1.0` |

So the casing is `10 dp` under a walk and `11 dp` under a ride. The stroke is drawn on top because `lineSortKey` 1 sorts above 0 within the annotation layer.

`lineBorderColor` and `lineBorderWidth` are deliberately `null`. The code comment explains why: Mapbox insets the border into the line width, so a border as thick as the old casing erased the coloured fill.

`lib/features/map/mapbox_map_manager.dart` also sets the annotation manager's global cap and join:

```dart
await _polylineManager?.setLineCap(LineCap.ROUND);
await _polylineManager?.setLineJoin(LineJoin.ROUND);
```

`PolylineRendererService` also sets `lineJoin: LineJoin.ROUND` per annotation. Caps are manager-level because `PolylineAnnotationOptions` exposes `lineJoin` but not `lineCap`.

`MapboxMapManager.setPolylineAnnotations` replaces the whole annotation set atomically: it caches the options, calls `deleteAll()`, then `createMulti(cached)` under a generation check. That prevents a stale line from surviving a theme switch or a GPS update.

The separate **legacy / connector** path, `MapboxMapManager.setRoutePolyline`, defaults to:

```dart
Color color = Colors.blue,
double width = 5.0,
double opacity = 0.8,
Color? casingColor,
double? casingWidth,
```

It also draws an optional casing plus a coloured stroke, with `lineSortKey` 0 and 1 and round joins. Its stroke uses `color.withValues(alpha: opacity).toARGB32()` and `lineOpacity: opacity`, which double-applies the alpha at the default `0.8`. This path is not the main journey renderer and is not the source of the reported white/black line.

### Colour values and integer conversion

`lib/design/navi_colors.dart`:

```dart
static const routeBlue      = Color(0xFF1A73E8); // light walk
static const routeBlueDark  = Color(0xFF4D94FF); // dark walk
static const transitGreen   = Color(0xFF00875A); // ride
static const routeCasingLight = Color(0xFFFFFFFF);
static const routeCasingDark  = Color(0xFFFFFFFF);
```

`Color.toARGB32()` produces the expected unsigned 32-bit ARGB value:

| Colour | ARGB32 int | Hex |
| --- | ---: | --- |
| light walk blue | `4279923688` | `0xFF1A73E8` |
| dark walk blue | `4283274495` | `0xFF4D94FF` |
| ride emerald | `4278224730` | `0xFF00875A` |
| white casing | `4294967295` | `0xFFFFFFFF` |

The Android plugin receives the Dart `int` as a `Long` and calls `toInt()`, for example:

```kotlin
options.withLineColor(it.toInt())
```

That preserves the low 32 bits, so `0xFF1A73E8` becomes the signed Kotlin `Int` with the same bit pattern. The colour is not being corrupted by the int conversion.

Opacity is also correct in the main renderer: `lineOpacity: 1.0` on both casing and stroke. The blue/emerald values are genuinely passed to Mapbox today.

One incidental observation: the legacy `MapboxMapManager.setRoutePolyline` path computes `color.withValues(alpha: opacity).toARGB32()` **and** sets `lineOpacity: opacity`. At the default `opacity = 0.8`, that would apply alpha twice (effectively 0.64) on the connector line. It does not affect the main `PolylineRendererService` route, which uses `lineOpacity: 1.0`, and it is not related to the white/black symptom.

### Why the old build showed white/black

The old route used one annotation:

```dart
lineColor: routeColor.toARGB32(),       // blue / emerald
lineWidth: 6.0 or 7.0,
lineOpacity: 1.0,
lineBorderColor: casingColor.toARGB32(), // white or #12161C
lineBorderWidth: 4.0,
lineJoin: LineJoin.ROUND,
```

`line-border-width` is rendered inside the line width. With `4.0` on each side:

- walk: `6.0 - (2 * 4.0) = -2.0` — no fill left;
- ride: `7.0 - (2 * 4.0) = -1.0` — no fill left.

Only the border survives. In light mode the border was white; in dark mode, before `eadd536`, it was `#12161C`, which reads as black on the night map. That is the reported symptom.

The current code fixes this by removing `lineBorder*` and drawing the casing as a separate wider annotation beneath the stroke.

## 5. Question 3: raw walking Directions result and “Approximate route”

The walking service is `lib/services/walking_directions_service.dart`. It requests:

```text
GET https://api.mapbox.com/directions/v5/mapbox/walking/{from};{to}
    ?geometries=geojson&overview=full&alternatives=true&access_token=...
```

with a **5 second timeout**.

A raw request was made with the local `MAPBOX_TOKEN` for a real Nairobi route:

```text
from = 36.816700,-1.283300   (lng,lat)
to   = 36.798000,-1.300000   (lng,lat)
```

Result:

| Field | Value |
| --- | --- |
| HTTP status | `200` |
| Elapsed | `2307 ms` |
| Routes returned | `1` |
| Geometry points | `126` |
| First point | `36.816716,-1.283332` |
| Last point | `36.798085,-1.299983` |
| Distance | `3488.734 m` |
| Duration | `2674.352 s` |
| Weight name | `pedestrian` |

An earlier request for another real route also succeeded with `HTTP 200`, `143` points, and `4098.415 m` distance. So the token and the walking profile are working from this machine, and the API returns full road geometry, not a straight line.

### Why “Approximate route” can still appear

`RouteSegment.approximate` is `true` only when the walking service falls back:

1. no usable token (`MapboxConfig.accessToken` empty);
2. HTTP status other than `200`;
3. response cannot be parsed, or has no usable `routes[].geometry.coordinates`;
4. request times out after 5 seconds;
5. any other exception.

A valid token alone does **not** guarantee a real route. The app's token is compile-time:

```dart
static const String accessToken = String.fromEnvironment(
  'MAPBOX_TOKEN',
  defaultValue: '',
);
```

`dart_defines.json` being present on the development machine does not mean the installed APK was built with `--dart-define-from-file=dart_defines.json`. If the APK was built without it, `accessToken` is empty and every walking leg becomes the two-point straight fallback with `approximate: true`.

If the token is present, the remaining likely causes are an HTTP error, a timeout, or an unparseable response. The raw request took 2.3 s, well under the 5 s timeout, so the timeout is not inherently too tight, but a slow mobile network could still hit it.

The service logs every failure:

```text
[WALK] directions failed ...
```

No actual app log was captured in this audit because no device was attached. A useful diagnostic is to check the walk geometry itself:

- `126+` points following roads: the real Directions result was used;
- exactly `2` points forming a straight line: the fallback was used and `approximate` is `true`.

## 6. Question 4: where matatu coordinates come from

Matatu legs are **not** built from Mapbox road geometry. They come from hand-drawn corridor polylines in `lib/data/nairobi_corridors_seed.dart`.

The normal path in `lib/services/route_builder_service.dart`:

- **same corridor:** `_getCorridorSlice(boardingCorridor, boardingCoord, alightingCoord)` finds the nearest vertices on `CorridorData.polyline`, slices them in travel order, and adds the exact stage endpoints. It does not call Directions.
- **multi-corridor:** `_buildMultiCorridorRoute` slices the boarding corridor, inserts a walking transfer, then slices the alighting corridor. Each ride geometry is still a hand-drawn corridor slice.
- **busy-corridor bypass:** `_buildBusyCorridorBypass` also uses `_getCorridorSlice` on the quieter corridor.
- **no-corridor fallback:** `_buildDirectStageRide` uses exactly `[boardingCoord, alightingCoord]`, a straight stage-to-stage chord.

`docs/TRANSPORT_DATA_SPEC.md` confirms that corridor polylines are hand-drawn and that GTFS `shapes.txt` road geometry is **not yet imported**.

So the answer is:

- most matatu legs: **hand-drawn corridor geometry**, not Mapbox roads and not straight stage-to-stage chords;
- no-corridor fallback: **straight chord**;
- walking and car legs: Mapbox Directions road geometry.

This means a matatu line can look schematic and can leave the actual road, even though the route line itself is drawn correctly.

## 7. Question 5: GeoJSON source + `LineLayer` migration

**Feasible: yes.** The APIs exist in `mapbox_maps_flutter 2.25.1` and in the currently pinned `2.26.0`.

Verified in both package versions:

- `GeoJsonSource` (`lib/src/style/source/geojson_source.dart`);
- `GeoJsonSource.updateGeoJSON(String geoJson)`;
- `LineLayer` (`lib/src/style/layer/line_layer.dart`) with:
  - `lineColor`, `lineWidth`, `lineOpacity`;
  - `lineJoin`, `lineCap`, `lineSortKey`;
  - `lineDasharray` (and expression form);
- `MapboxMap.style.addSource`, `addLayer`, `addLayerAt`.

A sensible migration shape:

1. One GeoJSON source containing the route as a `FeatureCollection` (or one source per mode if separate styling is easier).
2. Two line layers over the same source:
   - **casing layer** first: white, `strokeWidth + 4`, round cap/join;
   - **stroke layer** second: mode colour, `6/7 dp`, round cap/join.
3. Insert both layers above the basemap's road/traffic layers but below the puck and marker layers, using `addLayerAt` with an explicit `LayerPosition` (or add them before the point annotation layer).
4. Use a third dashed line layer for the travelled path if dashes are wanted; `lineDasharray` already exists. The current travelled path is a semi-transparent grey solid line, so dashing is optional.
5. Re-add the source and layers after every style load and theme switch; Mapbox drops them when the style changes. The existing `_reapplyCachedAnnotations` lifecycle is the natural place to extend.

What the migration would touch:

| File | Impact |
| --- | --- |
| `lib/services/polyline_renderer.dart` | stop producing `PolylineAnnotationOptions`; produce GeoJSON features and layer specs instead |
| `lib/features/map/mapbox_map_manager.dart` | own source/layer creation, insertion order, style-load re-add, updates, cleanup |
| `lib/features/map/mapbox_layers.dart` | update the legacy `setRoutePolylines` wrapper |
| `lib/widgets/route_preview/route_preview_polyline.dart` | adapt the preview builder to the new model |
| `lib/screens/home_screen.dart`, `lib/viewmodels/active_journey_viewmodel.dart` | callers keep the same high-level render API, but cached options change |
| `test/services/polyline_renderer_test.dart`, `test/widgets/route_preview_polyline_test.dart` | replace `PolylineAnnotationOptions` assertions with pure layer/style assertions |
| Android/iOS smoke testing | verify z-order, style reload, theme switch, and line updates on device |

Risks and caveats:

- **Layer ordering is the main risk.** `lineSortKey` only sorts features inside one layer; it does not order layers. Use `addLayerAt`/insertion order, not sort keys, to place casing below stroke.
- **Still do not use `line-border-width`** for the casing. The inset behaviour is the original bug. Use two layers.
- **Style reload is the second risk.** Sources and layers disappear with the style. The current annotation manager already has a reapply path; the new source/layers need the same treatment.
- **More moving parts.** The annotation manager is currently simple and testable without a style. A style-layer migration needs a `MapboxMap` and a loaded style, so unit tests must test the geometry/style model separately from the native renderer.
- **No version blocker.** `2.25.1` and `2.26.0` both expose the required API, so the migration does not require an SDK upgrade or downgrade.

The migration is technically feasible, but it is **not necessary to fix the reported colour bug**. The colour bug is already fixed in the working tree by the two-annotation casing-under-stroke approach. Migrating to GeoJSON + `LineLayer` is a separate refactor that would mainly improve layer-order control and dash support.

## 8. Recommended next steps

1. **Rebuild and reinstall the current working tree** with the token, for example:
   ```text
   flutter build apk --release --dart-define-from-file=dart_defines.json
   ```
   Install that APK, not the existing `app-release.apk`, and retest both themes.
2. **Check the installed build date** on the phone and compare it with the APK timestamp. If the phone still has the old build, the white/black result is expected.
3. **Capture one real walking request / log line** from the phone:
   ```text
   adb logcat | Select-String "\[WALK\]"
   ```
   This distinguishes “no token” from an HTTP, timeout, or parse failure. If a walk leg has exactly two points, it is the straight fallback.
4. **If the current build still shows white/black**, inspect the annotation layer order on the device. A GeoJSON `LineLayer` migration is the reliable way to pin the route above the style's road/traffic layers.
5. **If the line is blue but the matatu section looks wrong**, that is a separate data problem: corridor polylines are hand-drawn and GTFS `shapes.txt` is not imported yet.

## 9. What was not proven

- No physical device was connected, so the installed APK, its build timestamp, and its runtime logs were not inspected.
- The exact layer order of Mapbox annotation managers relative to the navigation style's road/traffic layers was not verified on-device.
- No app-side `[WALK] directions failed` log was captured, so the precise reason for `approximate: true` in the app is still unknown.

The code and build-artifact evidence is sufficient to identify the old `lineBorder*` renderer as the likely cause. The remaining device checks are for confirmation, not for discovering a new colour bug.
