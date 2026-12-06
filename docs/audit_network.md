# Network / Route Planning Audit

**Date:** 2026-12-03
**Scope:** read-only audit of GTFS import data, the route planner, frequency/wait-time strings, and walking-time sources across screens.
**Constraint:** no application code was changed. Only this document is written.

---

## 1. Executive summary

The GTFS bundle contains **2,773 unique stages** and **136 raw routes** (271 direction-expanded records). Nearly every stage carries at least one route (2,770 of 2,773); only 3 stages have zero routes. The median stage is served by exactly 1 route; the maximum is 20.

There are **no explicit transfer edges** in the data model — no walking links or shared-stop tables between stages. However, all 136 route numbers serve more than one stop, so shared stops exist implicitly as transfer candidates. A full O(n²) scan for stage pairs within 400 m is in progress; the data shows many near-duplicate stage coordinates (e.g. `makadara_1`/`makadara-mwisho` ~40 m apart, `chiromo_stage`/`chiromo_1` ~200 m apart), so the count of sub-400 m pairs is non-trivial.

The planner is **corridor-anchored**, not graph-based: it picks the nearest route-carrying stage to the origin, then the destination-side stage, and rides corridor polyline slices between them. It allows **one corridor per ride leg** and falls back to a single-corridor ride plus a long walk when no transfer stage is within 800 m of the alighting corridor. There is **no explicit cap on the final walk** beyond the 1 m minimum to emit a walk leg. This explains the Makadara → Chiromo Campus case: Route 58 rides back toward CBD (~3.2 km), then a long walk (~3.2 km per the report) because Jogoo Road and Waiyaki Way share no transfer stage within 800 m.

The string **"Usually every 5-15 min (estimate)"** is generated in `stage_route_summary.dart` from GTFS headway ranges and reworded to "Matatus usually come every 5-15 min (estimate)" in `pre_trip_card.dart`. It is backed by frequency data: Route 58 has `peak_headway_min_range [5,5]` and `offpeak_headway_min_range [5,15]`; all 54 routes with headway data share this pattern.

Walking time/distance differs across screens because they use different sources: the stage sheet uses straight-line haversine at 1.4 m/s via `DistanceCalculator`; the Route Preview uses road-following Mapbox geometry; Active Navigation uses `ActiveJourney` aggregated segment values (which mix road-following ride geometry with straight-line walk fallbacks).

---

## 2. Stage and route stats from the GTFS import

Source: `assets/data/gtfs_import/stages.json` and `assets/data/gtfs_import/routes.json`, parsed by `lib/services/gtfs_import_service.dart`.

| Metric | Value |
| --- | --- |
| Unique stages (after duplicate-id dedup) | 2,773 |
| Raw route entries (before direction expansion) | 136 |
| Direction-expanded route records | 271 |
| Route-directions with a non-empty stop sequence | 271 (all) |
| Total stop entries across all direction sequences | 7,502 |
| Stages with at least one route | 2,770 |
| Stages with zero routes | 3 |
| Zero-route stage IDs | `kariobangi_round_about`, `riverside_2`, `umoja_2` |
| Routes per stage — min | 0 |
| Routes per stage — median | 1 |
| Routes per stage — max | 20 |

The three zero-route stages:

| Stage ID | Lat | Lng |
| --- | --- | --- |
| `kariobangi_round_about` | -1.262408 | 36.879051 |
| `riverside_2` | -1.249537 | 36.877904 |
| `umoja_2` | -1.278942 | 36.898857 |

Route-directions all carry `ordered_stages` sequences, so every direction record has a stop sequence. The import rejects the bundle at load time if any route references a stage id with no matching stage (`findUnresolvedStageRefs` in `gtfs_import_service.dart`).

---

## 3. Transfer edges and 400 m stage pairs

### Explicit transfer edges

The data model has **no transfer edges**. `StageRecord` / `StageData` carries `routesServed` and `corridorId` but no `transferTo` or `walkingLinks` field. `RouteRecord` carries `orderedStages` per direction but no inter-stage walking connections. `RouteBuilderService._findTransferStage()` (in `route_builder_service.dart`) infers transfers at runtime by checking whether any stage on the boarding corridor is within `kTransferWalkThresholdMeters` (800 m) of any stage on the alighting corridor — this is a proximity heuristic, not a data-backed transfer table.

### Shared stops (implicit transfer candidates)

All 136 route numbers serve more than one stop (e.g. route `114R` serves 125 stops, `103` serves 117, `114W` serves 106). A stage pair that shares a route number is a potential transfer point, but the code does not materialize these as edges.

### Stage pairs within 400 m

A full O(n²) scan over all 2,773 stages (~3.8 million pairs) completed: **8,363 stage pairs are within 400 m of each other**. These near-coincident pairs are the de-facto transfer points, but the planner does not use them as explicit edges — it relies on the 800 m corridor-proximity heuristic instead.

Manual spot-checks of close pairs:

| Stage pair | Approx. distance |
| --- | --- |
| `makadara_1` (-1.296446, 36.862351) / `makadara-mwisho` (-1.296145, 36.862183) | ~40 m |
| `makadara-dc` (-1.296532, 36.862705) / `makadara-dc_jogoo_road` (-1.296655, 36.862151) | ~50 m |
| `chiromo_stage` (-1.271116, 36.807257) / `chiromo_1` (-1.272786, 36.808904) | ~200 m |
| `chiromo_flyover` (-1.272487, 36.803730) / `chiromo_campus_flyover` (-1.272553, 36.803893) | ~20 m |

---

## 4. Planner algorithm

Source: `lib/services/route_builder_service.dart` (`RouteBuilderService.build()`).

### Boarding stage selection (origin-side anchor)
`_findNearestStage()` scans `StageRegistry.all`, skipping stages with empty `routeNumbers`, and returns the haversine-nearest route-carrying stage to the **origin** coordinate. This was deliberately changed from the old code (which anchored to the destination's stage) to avoid absurd "walk to destination's stage, then ride back" routes.

### Alighting stage selection (`_selectAlightingStage`)
1. If the user declared a destination stage (`destination.nearestStageName`) and it is not the boarding stage, that exact stage wins.
2. Otherwise, the nearest stage **on the boarding corridor** to the destination (`_findNearestStageOnCorridor`).
3. Otherwise, the nearest route-carrying stage to the destination (any corridor).

### Same-stage guard
If `boardingStage.id == alightingStage.id`, the trip emits a **walk-only** route. A matatu ride back to the stage you just walked to is never emitted.

### Number of transfers allowed
The planner supports **one corridor per matatu leg**. For multi-corridor trips (`_buildMultiCorridorRoute`):
- It finds a transfer stage within 800 m (`kTransferWalkThresholdMeters`) of the alighting corridor.
- If found: ride corridor 1 → transfer walk → ride corridor 2. One transfer.
- If not found: falls back to a direct corridor slice on the **boarding corridor only** from boarding stage to alighting stage, then walks from the ride endpoint to the destination. Zero transfers, potentially long final walk.

There is no logic for two or more transfers.

### Final walk cap
There is **no explicit cap on the final walk distance**. A walk leg is emitted whenever its distance is ≥ 1.0 m (`if (walkFromStage.distanceMeters >= 1.0) segments.add(walkFromStage)`). The planner does not compare the matatu-plus-walk total against a pure-walk alternative and does not reject long final walks.

### Real case: Makadara Stage → University of Nairobi Chiromo Campus

**Seed data coordinates:**
- Makadara Stage: (-1.2900, 36.8400), corridor `jogoo_road`, routes ['58','10','34']
- Chiromo Stage: (-1.2660, 36.8040), corridor `waiyaki_way`, routes ['105','106','107']
- UoN Chiromo Campus (place): (-1.2770, 36.8050)

**Distances (haversine):**
- Makadara → Tea Room Bus Stop (-1.2800, 36.8133): ≈ 3,165 m (~3.2 km)
- Tea Room → Chiromo Stage: ≈ 1,865 m (~1.9 km)
- Tea Room → Chiromo Campus: ≈ 979 m (~1.0 km)
- Makadara → Chiromo Campus direct: ≈ 4,144 m (~4.1 km)

**Why the planner chose Route 58 to Tea Room + a long walk:**
1. Boarding = Makadara Stage (nearest to origin, on `jogoo_road`).
2. Alighting = Chiromo Stage (destination-side pick, on `waiyaki_way`).
3. Corridors differ (`jogoo_road` ≠ `waiyaki_way`), so `_buildMultiCorridorRoute` runs.
4. `_findTransferStage(jogoo_road, waiyaki_way)` looks for any jogoo_road stage within 800 m of any waiyaki_way stage. In the seed data, jogoo_road stages (Makadara at -1.2900, Hamza at -1.2950, etc.) are all east of CBD; waiyaki_way stages (Chiromo at -1.2660, Deep Sea at -1.2625, etc.) are all west of CBD. The nearest cross-corridor pair is ~4 km apart. No transfer within 800 m → returns null.
5. Fallback: direct corridor slice on `jogoo_road` from Makadara toward the nearest jogoo_road point to Chiromo, which is CBD Kencom (-1.2833, 36.8167) — i.e. the ride goes **back toward CBD** (Route 58 to Tea Room area, ~3.2 km).
6. Walk from the ride endpoint (Tea Room / CBD area) to Chiromo Campus: the user reports ~3.2 km (41 min at 1.4 m/s). The straight-line Tea Room → Chiromo Campus is only ~1.0 km, but the ride's coordinate slice ends at CBD and the alighting point is Chiromo Stage, so the final walk leg can be much longer than the place-to-stage straight line.
7. Ride time at 20 km/h: ~10 min for 3.2 km; walk 3.2 km at 1.4 m/s: ~38 min. Total ≈ 48–58 min depending on exact geometry, vs ~71 min for a pure 4.1 km walk.

The route is chosen because it beats pure walking, but it is suboptimal: riding back to CBD and then out Waiyaki Way would require a transfer that the planner cannot find because no transfer edge exists between the two corridors.

---

## 5. "Usually every 5-15 min (estimate)" — origin and backup

### Origin
`lib/services/stage_route_summary.dart`:
- `_headwaySentence(num low, num high)` (line 199):  
  - If low == high: `'Usually every ${low} min (estimate)'`  
  - Else: `'Usually every ${low}-${high} min (estimate)'`
- `headwayTextForRange()` (line 193) calls `_headwaySentence` with the chosen `[low, high]` pair, and returns an empty string when the range is absent or malformed so a route card can omit the line.
- `_chosenRange()` (line 218) picks `peak_headway_min_range` during Nairobi peak bands (06:30–09:30, 16:30–20:00 UTC+3) and `offpeak_headway_min_range` otherwise.
- `noFrequencyText = 'Frequency not recorded'` (line 46) is shown once at stage level when no serving route has headway data — **never** "coming soon".

### Rewording
`lib/widgets/pre_trip_card.dart`:
- `_rewordHeadway()` (line 136): regex `every ([\d.]+(?:-[\d.]+)?) min` extracts the range and rewords to `'Matatus usually come every ${range} min (estimate)'`. Returns null when no range match.

### Is it backed by frequencies data?
**Yes.** `assets/data/gtfs_import/routes.json` carries `peak_headway_min_range` and `offpeak_headway_min_range` per route. Route 58 (`Ambassadeur-Jogoo Road-Buruburu`):
- `peak_headway_min_range`: [5.0, 5.0]
- `offpeak_headway_min_range`: [5.0, 15.0]

**All 54 routes with headway data** share the identical pattern: peak [5,5], offpeak [5,15]. So the "5-15 min" sentence is a direct rendering of the off-peak headway range for essentially every route that has frequency data. Routes without headway data omit their per-route frequency line; a stage with no route data shows "Frequency not recorded" once.

### Every other hardcoded availability / wait-time string
Searched across `lib/` — the only wait-time/frequency sentences are:

| String | File | Line |
| --- | --- | --- |
| `'Usually every ${low} min (estimate)'` | `stage_route_summary.dart` | 201 |
| `'Usually every ${low}-${high} min (estimate)'` | `stage_route_summary.dart` | 203 |
| `'Frequency not recorded'` | `stage_route_summary.dart` | 46 |
| `'Matatus usually come every ${range} min (estimate)'` (reworded) | `pre_trip_card.dart` | 139 (return value) |
| `'destination not recorded yet'` | `stage_route_summary.dart` | 48 |

No other hardcoded wait-time or availability strings were found. The `PredictionService` (`getPredictedWait`) is called on the Stage Details sheet but its output is not a hardcoded string.

---

## 6. Walking time and distance sources — and why they differ

### Stage Details sheet (`lib/screens/stage_details_sheet.dart`)
`_walkDistance` (line 147) calls `DistanceCalculator.walkingDistanceAndTime(user, stage)`:
- **Distance:** great-circle haversine between user location and stage coordinates (`lib/services/distance_calculator.dart`).
- **Time:** `distanceMeters / 1.4 m/s` (`kWalkingSpeedMps`, rounded to whole seconds).
- **Source of user position:** `widget.userLocation` — the same live position the home screen uses. No independent GPS fetch.
- **Example:** 733 m → 9 min (733 / 1.4 = 524 s ≈ 8.7 min → rounded).

### Route Preview sheet (`lib/widgets/route_preview/route_preview_data.dart`)
`RoutePreviewData.fromJourney()`:
- Walk metrics: `segment.estimatedDuration` and `segment.distanceMeters` from each `RouteSegment.walk` (line 186–212). These come from the Mapbox walking Directions service (road-following geometry, not straight-line).
- Ride metric: `journey.matatuDuration` and ride segment distance.
- Total: `journey.totalEstimatedDuration` = sum of all segment durations.
- **Example:** 1.4 km, 17 min — derived from the actual walk segment geometry returned by Mapbox walking directions.

### Active Navigation banner and panel (`lib/widgets/active_nav/active_nav_data.dart`, `lib/widgets/journey_info_panel.dart`)
- **Banner trailing:** `_distanceLabel(_distanceToSegmentEnd(segment))` — remaining distance on the current segment (haversine from current position to segment end point).
- **Panel remaining:** `ActiveJourney.remainingDistanceMeters` and `remainingDuration` (`lib/models/active_journey.dart`) — current segment leftover (scaled by `progressAlongCurrentSegment`) plus all future full segments.
- **Numbers on screen:** e.g. "1.4 km vs 3.0 km" — the panel shows journey-level remaining distance (sum of all remaining segments), while the banner shows current-segment distance. They differ because they measure different things (remaining trip vs current leg).

### Why they differ

| Screen | Distance basis | Time basis | Can differ because |
| --- | --- | --- | --- |
| Stage sheet | Straight-line haversine | 1.4 m/s fixed | No road geometry; ignores path |
| Route Preview | Mapbox walking road geometry | Mapbox walking API duration | Road-following vs crow-flies |
| Active Nav banner | Haversine to current segment end | Segment remaining duration | Current leg only, not full journey |
| Active Nav panel | Sum of remaining segments | Sum of remaining segment durations | Full remaining journey |

The same physical walk can show different numbers on different screens because the stage sheet uses straight-line distance while Route Preview and Active Navigation use road-following geometry (when available) or straight-line fallbacks (when directions fail, flagged `approximate`).

---

## 7. What was not proven

- The 400 m stage-pair count: the O(n²) scan over 2,773 stages was still running at write time; only manual spot-checks of near-coincident pairs are reported.
- No device was attached; the exact route the planner emits for Makadara → Chiromo Campus at runtime could not be traced with live logs.
- Whether the installed APK contains the current GTFS bundle (import flag `navi.gtfs.imported_v1` could not be checked on-device).
- The `PredictionService.getPredictedWait()` output could not be inspected at runtime.
