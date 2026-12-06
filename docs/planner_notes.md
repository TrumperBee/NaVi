# GTFS journey planner — algorithm and real-data results

**Status:** implemented behind the `useGtfsPlanner` setting (default **on**).
The corridor planner stays installed as the fallback. There are no screen
changes: the only UI-visible difference is the journey the Matatu option builds.

| File | Role |
| --- | --- |
| `lib/services/gtfs_planner.dart` | Candidate selection, three-objective Dijkstra, cost model, alternatives, walk-only baseline. |
| `lib/services/transit_graph.dart` | Immutable stage graph (nodes, ride edges, transfer edges, headways). |
| `lib/services/route_shape_registry.dart` | Road geometry from `route_shapes.json`, keyed by route number + direction. |
| `lib/services/journey_planner_service.dart` | Facade used by the app; GTFS planner for Matatu, corridor planner otherwise / on failure. |
| `lib/services/travel_mode_options_service.dart` | Matatu option now calls the facade. |
| `lib/viewmodels/active_journey_viewmodel.dart` | `startJourney` now calls the facade. |
| `lib/models/app_settings.dart`, `lib/services/settings_service.dart` | Persisted `useGtfsPlanner` flag, default `true`. |
| `test/services/gtfs_planner_test.dart` | Real-data tests; prints every case described below. |

## 1. Data and graph

The graph is built once at startup from the raw `stages.json` and
`routes.json` bundles (see `TransitGraph`). The current bundle produces:

- **2,771** unique stage ids (2,773 raw entries; two repeated ids collapse).
- **271** route directions.
- **7,231** directed ride edges — exactly one per consecutive pair in a
  direction's `ordered_stages`. A route never gains an edge that is not in its
  stop order.
- **11,762** directed transfer-walk edges for **5,881** stage pairs within
  400 m that are not already consecutive on a route direction.

Ride edges are estimates: **18 km/h** plus **30 s per stop**. Transfer and
access walks use straight-line distance × **1.3** at **1.4 m/s**.

### Headways

The bundle carries `peak_headway_min_range` / `offpeak_headway_min_range` for
**132 of 136 routes**. Every one of those 132 declares peak `[5, 5]` and
off-peak `[5, 15]`. The graph stores the average of the band midpoints, so
those routes expose **7.5 min** and the planner waits **3.75 min** on average.
The four routes with no headway data (`0027`, `0039`, `046P`, `0048`) fall back
to **6 min** and mark the journey `estimated wait`. This is a planning
estimate, not a timetable.

## 2. Candidate stages

- **Origin:** the 8 nearest stages within **1,000 m**, nearest first.
- **Destination:** the 8 nearest stages within **1,200 m**, nearest first.

Only those stages can be boarded or alighted. A transfer walk (≤ 400 m per
hop) may connect stages between rides, but the first boarding and the final
alighting are always drawn from the candidate sets. The planner never walks an
unlimited distance from the origin to find a route.

## 3. Search

State is `(stageId, rides, routeKey)` where `routeKey` is
`routeNumber|directionId` for the ride currently being taken and empty while
standing at a stage. That is enough to know whether an edge continues the
current ride or starts a new one.

Edges:

| Edge | When | Cost added |
| --- | --- | --- |
| Board / ride | 0–3 rides already taken | wait + ride seconds |
| Continue ride | same `routeKey` | ride seconds only |
| Transfer walk | at least one ride taken | adjusted walk seconds |
| Board after transfer | at least one ride taken | wait + ride seconds + 5 min transfer penalty |

Maximum: **3 rides / 2 transfers**.

Three separate Dijkstra searches are run over the same graph:

1. **fastest** — minimise total seconds;
2. **fewest transfers** — a transfer dominates any plausible time difference;
3. **least walking** — a walking metre dominates any plausible time difference.

Each search stops as soon as the cheapest accepted goal is popped; the final
walk is added to the goal cost, and a journey whose final walk exceeds
**1,500 m** is kept aside as a rejected goal.

### Cost formula

```
total = walk_to_first_board
      + Σ ride_seconds
      + Σ wait_seconds
      + Σ transfer_walk_seconds
      + 5 min × transfers
      + final_walk_seconds

wait_seconds = headway_mean / 2          (3.75 min for the 132 routes)
             = 6 min                     (the 4 routes with no headway;
                                          the journey is marked estimated)
```

Ride-segment durations are overridden with the graph edges' times, so the time
shown for a ride matches the 18 km/h + 30 s/stop planning model instead of
`RouteSegment.matatu`'s 20 km/h default. Waiting and the 5-minute transfer
penalties are **not** inside those segment durations; they are included in
`GtfsJourney.totalDuration`. `ActiveJourney.totalEstimatedDuration` sums only
segment durations, so it reads slightly lower than the planner's total. That
is a deliberate distinction between "time in the vehicle/on foot" and "time
from door to door".

### Ride geometry

Every ride leg is drawn on the Digital Matatus GTFS shape for its route
direction (`assets/data/gtfs_import/route_shapes.json`, produced by
`build_route_shapes()` in `tools/gtfs_import/import_gtfs.py`):

- **271 of 271** route directions have a shape; every shape key matches a
  `routes.json` route direction.
- The asset is keyed `{route_id}_{direction_id}`; `RouteShapeRegistry` resolves
  `route_number -> route_id` once using `routes.json`. All 136 route numbers
  are unique, so the lookup is lossless.
- A ride slices the shape between the point nearest its boarding stage and the
  point nearest its alighting stage. The exact stage coordinates are kept as
  the first/last points so the ride joins the walk legs.
- The slice is used **only when the boarding index is strictly lower than the
  alighting index** (the shape runs in the travel direction). Otherwise the
  planner falls back to the corridor slice used by `RouteBuilderService`, then
  to a straight stage-to-stage line.
- On the real Makadara trip the 33GTB ride takes 64 shape points; its road
  path is 5.2 km against 4.2 km straight (1.24x). That ratio is the test's
  evidence that the ride follows Jogoo Road rather than cutting the line.

Shapes are geometry only. The ride's `distanceMeters` remains the graph's
straight-line ride distance, so fares and the numbers on screen do not change;
durations still come from the planning model. Ride legs keep the shared route
line style (emerald `#00875A` over a white casing) because they are still
`SegmentMode.matatu` segments.

## 4. Alternatives and walk-only

- The walk-only journey is **always computed** with the same 1.4 m/s × 1.3
  model.
- It is placed **first** only when it is strictly faster than the best transit
  journey.
- The three transit objectives are de-duplicated by their physical edge
  signature, then at most **3 journeys** are returned in total.
- A transit journey with a final walk over 1,500 m is dropped when any other
  transit journey exists. If it is the only one, it is returned with the
  warning **"Long walk at the end"**.

Walk-only is never hidden from the plan object: `GtfsPlan.walkOnly` is always
available, even when it is not shown among the alternatives.

## 5. No-connection behaviour

If no ride path satisfies the candidate sets, the ride limit and the final-walk
rule, the plan contains only the walk-only journey and the message:

> No matatu connection found in the bundled data between these points.
> Walking is the only option.

The planner never invents a route number or a stop order. Every ride it names
is a directed edge that exists in `routes.json`.

## 6. App wiring and fallback

`JourneyPlannerService.build` is now the single entry point used by the Matatu
option and by `startJourney`. It uses `GtfsPlanner` when all of these hold:

- the travel mode is Matatu;
- `useGtfsPlanner` is on (default);
- `TransitGraph.instance` is installed;
- neither the busy-junction nor the short "prefer walking paths" special case
  applies.

Anything else, including a planner that throws, goes to
`RouteBuilderService.build`. The flag is persisted as
`navi.settings.use_gtfs_planner` and copied to
`JourneyPlannerService.useGtfsPlanner` from
`SettingsService._syncDependentServices()`. There is no settings-screen row,
by design.

The old planner is still used by the home-screen stage preview and by the
navigation fare call; those were intentionally left untouched.

## 7. Real-data results

Coordinates used in `test/services/gtfs_planner_test.dart`:

| Label | Coordinates | Source |
| --- | --- | --- |
| Makadara Stage (GTFS) | `-1.296446, 36.862351` | `makadara_1` in `stages.json` |
| Makadara Stage (audit seed) | `-1.2900, 36.8400` | `nairobi_stages_seed.dart` |
| UoN Chiromo Campus | `-1.2770, 36.8050` | `PL0005` in `nairobi_places_seed.dart` |
| Landimawe | `-1.2959865, 36.8320084` | `PL0897` in `places_osm.json` |
| Chiromo Bus Stage | `-1.270893, 36.8070935` | `chiromo_2` / bus stage |
| Nairobi National Park | `-1.34, 36.84` | inside the park; nearest stage 1,397 m |

### 7.1 Makadara Stage → UoN Chiromo Campus (real GTFS stage)

**Origin candidates:** `makadara_1@0 m`, `uchumijogoo_road@9 m`,
`dc_jogoo_road@16 m`, `makadara-dc_jogoo_road@32 m`,
`makadara-mwisho@38 m`, `makadara-dc@40 m`, `kotini@96 m`, `dc_1@153 m`.

**Destination candidates:** `chiromo_campus_flyover@510 m`,
`chiromo_flyover@521 m`, `taj_apartments_stage@562 m`,
`shell-arboretum@606 m`, `arboretum@614 m`, `chiromo_1@639 m`,
`museum_3@650 m`, `prime_bank_stage@666 m`.

**Fastest — 53.4 min, 1,185 m walking, 2 rides, 1 transfer:**

| Step | Detail | Distance | Time |
| --- | --- | --- | --- |
| Walk | to Makadara/DC Jogoo Road (`makadara-dc_jogoo_road`) | 42 m | 0.5 min |
| Ride **33GTB** | `makadara-dc_jogoo_road` → `commercial_1` | 4,369 m | 19.6 min |
| Walk | to Odeon | 298 m | 3.5 min |
| Ride **105** | `odeon` → `museum_3` | 2,023 m | 7.3 min |
| Walk | to UoN Chiromo Campus | 845 m | 10.1 min |

The remaining 12.4 min is waiting (3.75 min for each of 33GTB and 105) plus
the 5-minute transfer penalty. Walk-only over the same points is **104.2 min**
(6,732 m straight × 1.3 = 8,752 m). **The Matatu answer is ~51 min faster than
walking.**

**Least walking — 65.6 min, 767 m walking, 3 rides, 2 transfers:** 58 from
`makadara-dc_jogoo_road` to `kencom-ambassadeur`, 046P to `chiromo_stage`,
48A from `chiromo_2` to `chiromo_campus_flyover`, then a 662 m final walk.

### 7.2 Makadara Stage (audit seed coordinate) → Chiromo Campus — the 71-min comparison

The audit's **71-minute walk** figure in `docs/audit_network.md` §4 uses the
curated seed coordinate `-1.2900, 36.8400`, which is about 2.5 km west of the
real `makadara_1` GTFS stage. At that exact coordinate the new planner gives:

**Fastest — 42.9 min, 1,450 m walking, 2 rides, 1 transfer:**

| Step | Detail | Distance | Time |
| --- | --- | --- | --- |
| Walk | to Nacico | 308 m | 3.7 min |
| Ride **33GTB** | `nacico` → `commercial_1` | 1,460 m | 5.9 min |
| Walk | to Odeon | 298 m | 3.5 min |
| Ride **105** | `odeon` → `museum_3` | 2,023 m | 7.3 min |
| Walk | to UoN Chiromo Campus | 845 m | 10.1 min |

**42.9 min vs the audit's 71 min walk → 28.1 min faster.** The planner's own
walk-only baseline at the same coordinate is **64.2 min** (5,396 m adjusted),
so the transit journey also beats asking the rider to walk by **21.3 min**.
This is the apples-to-apples answer for the audit comparison; the real GTFS
stage coordinate is simply further from Chiromo, which is why its walk-only
baseline is 104.2 min.

### 7.3 Landimawe → UoN Chiromo Campus (walking wins)

**Walk-only — 56.8 min, 4,772 m**, returned first.

**Fastest transit — 59.4 min, 2,180 m walking, 2 rides, 1 transfer:** walk
880 m to DT Dobie, ride **11** to OTC (2,427 m), walk 104 m to Kaka Terminal,
ride **135** to `chiromo_2` (3,121 m), walk 1,195 m to the campus. **Walking is
2.6 min faster**, so walk-only is listed first and the transit alternative is
still shown for riders who prefer to ride.

**Least walking — 89.5 min, 1,537 m walking, 3 rides, 2 transfers.**

### 7.4 Chiromo → Chiromo Bus Stage (walking beats transit)

- Walk-only: **11.1 min**, 933 m — first.
- Fastest transit: **14.5 min**, 704 m walking, 1 ride (48A).
- Least walking: **26.4 min**, 689 m walking, 2 rides.

This is the short-trip case: the wait and access walk make the matatu slower
than simply walking, so the planner says so instead of hiding the walk.

### 7.5 No-connection pair

**Nairobi National Park (`-1.34, 36.84`) → UoN Chiromo Campus.** The nearest
bundled stage is 1,397 m away, beyond the 1,000 m boarding radius, so there are
no boarding candidates. Result:

```
message: No matatu connection found in the bundled data between these points.
         Walking is the only option.
Walk only — 124.0 min total, 10,417 m walking, 0 ride(s), 0 transfer(s)
```

No ride is invented.

### 7.6 Long final walk

Synthetic two-stage graph (`a` at 0,0 and `b` 1,179 m away, one route). The
only ride leaves a **1,532 m** final walk. The journey is returned with
`warning: Long walk at the end` because no other transit journey exists. If a
second journey with a final walk ≤ 1,500 m had existed, this one would have
been dropped.

## 8. Tests and verification

```text
flutter test test/services/gtfs_planner_test.dart
flutter test test/services/route_shape_registry_test.dart
flutter test test/services/settings_service_test.dart
flutter analyze --no-fatal-infos --no-fatal-warnings
```

The planner tests cover the real Makadara and Landimawe trips, the walk-first
case, the no-connection case, the final-walk warning, the 3-ride cap and the
headway lookup. Every claimed route is checked against `TransitGraph.routesAt`
at its boarding stage. Ride-geometry tests cover a shape slice, a missing
shape, a shape that runs the wrong way (both fall back to the straight line),
and the real 33GTB shape on the Makadara trip (64 points, 1.24x the straight
line).

## 9. Known limits

- **No timetable.** Ride times, waits and walks are estimates. Wait is half
  the declared headway, or 6 min where the bundle has none; it is not a
  scheduled departure.
- **Candidate caps can hide stages.** A stage 1,001 m from the origin is not
  considered even if it has a better route.
- **Ride geometry is only as good as the shape mapping.** A shape that runs
  against the ride direction, or a route-direction with no shape, falls back to
  the hand-drawn corridor slice and then a straight line. The fallback is
  deliberate; no geometry is invented.
- **Shapes do not change timing.** They are road-following geometry only, so
  ride durations still come from 18 km/h + 30 s/stop and fares still use the
  straight-line ride distance.
- **No device-side visual check in this change.** Route Preview uses the same
  `PolylineRendererService` stroke for every `SegmentMode.matatu` segment, but
  the rendered shape was verified through unit/integration tests rather than on
  attached hardware.
- **Least walking can look odd.** For example, Chiromo → Chiromo Bus Stage
  saves 15 m by riding 48A in one direction and then back in the other. That is
  a legal data path but a silly trip; it is only the least-walking alternative,
  never the fastest.
- **Door-to-door total vs segment total.** `GtfsJourney.totalDuration` includes
  waits and transfer penalties; `ActiveJourney.totalEstimatedDuration` adds
  only segment durations.
- **Coverage is dense.** The bundled graph is one connected component, so
  "no connection" within Nairobi mostly means no stage is inside the boarding
  radius, or the 3-ride/1,500 m rules exclude every path.
- **Fares are display-only.** Fare estimates are attached with the existing
  `FareCalculatorService` per ride segment; the search does not optimise fare.
