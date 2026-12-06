# Search Pipeline Audit

**Date:** 2026-12-03
**Scope:** read-only investigation of why typing "kenyatta" does not find Kenyatta University and why near-complete typing is required.
**Reported symptom:** typing "kenyatta" does not surface Kenyatta University; user must type almost the whole name.
**Constraint:** no application code was changed. Only this document is written.

---

## 1. Executive summary

The local place layer **does** contain Kenyatta University (PL0006, type `institution`, aliases `['KU']`), and `PlaceRegistry.findMatching("kenyatta")` will match it via substring containment (score 0.9). However, the match then goes through `CorridorResolver.resolvePlace()`, which requires a corridor within 400 m and a stage on that corridor. Kenyatta University is at `(-1.1786, 36.9324)` — far from the CBD-biased corridor network — so it may resolve to "No transit data nearby" or be deprioritized.

Separately, the app has **two independent search entry points** with different data:
- **SearchOverlay / SearchViewModel** (the main overlay): places → stages → Mapbox geocoding. Kenyatta University is findable here as a local place.
- **DestinationSearchScreen** (a separate route): stages only, via a simple `contains()` on a precomputed name/corridor/area/routes index. Kenyatta University is **not** a stage, so it is never found here.

There is **no minimum character threshold** and **no debounce on the local search** — local results appear synchronously on every keystroke. The 400 ms debounce applies only to the Mapbox geocoding fallback.

The Mapbox geocoding request uses `autocomplete=true` but biases results to Nairobi CBD via `proximity=36.8167,-1.2833` and requests `limit=5` with `types=place,address,poi,neighborhood`. It omits `bbox`, `country`, and does not include `district` in types.

---

## 2. Search pipeline in order (with file names)

The transport data spec §3 mandates this order: **places → stages → Firestore community data → Mapbox geocoding**. The actual code implements it as follows:

### Layer 1 — NaVi indexed places (synchronous, local)

| File | Role |
| --- | --- |
| `lib/data/nairobi_places_seed.dart` | Curated seed list of 20 `PlaceRecord`s (areas, landmarks, institutions, buildings). |
| `lib/services/place_registry.dart` | `PlaceRegistry` — in-memory wrapper over `nairobiPlaces`. Exposes `findMatching()`, `findByName()`, `findExact()`. |
| `lib/services/corridor_resolver.dart` | `CorridorResolver.findPlacesByName(query)` → `PlaceRegistry.findMatching(query)`. Then `resolvePlace()` snap the place to the nearest corridor (≤ 400 m) and nearest stage on that corridor. |
| `lib/viewmodels/search_viewmodel.dart` | `_runLocalSearch()` calls `CorridorResolver.findPlacesByName()` and stage matching, dedupes, and emits `localPlace` / `exactStage` results immediately. |

### Layer 2 — NaVi indexed stages (synchronous, local)

| File | Role |
| --- | --- |
| `lib/data/nairobi_stages_seed.dart` | Curated stage seed (fallback before GTFS import). |
| `lib/services/stage_registry.dart` | `StageRegistry` — in-memory stage universe (seed or imported GTFS). |
| `lib/data/databases/stage_database.dart` | `StageDatabase.searchStages(query)` — scored substring/fuzzy match over name, area, road, county, routes. |
| `lib/services/corridor_resolver.dart` | `findExactStageMatch()` (exact/contains/fuzzy ≤ 2) and `findStagesByName()` (contains on name/area). |

### Layer 3 — Firestore community-contributed data (capability exists, not wired into overlay)

| File | Role |
| --- | --- |
| `lib/services/database/database_service.dart` | `searchPlaces(query)` — Firestore `startAt([query])` / `endAt(['$query\uf8ff'])` prefix range scan, `limit(20)`. |
| `lib/services/firestore_service.dart` | `FirestoreService.searchPlaces(query)` → delegates to `DatabaseService.searchPlaces()`. |

> **Gap:** `SearchViewModel` does **not** call `FirestoreService.searchPlaces()` or `DatabaseService.searchPlaces()`. Firestore community places are available as a capability but are not part of the active overlay search pipeline. They are referenced in `gtfs_import_service.dart` (line 364) for seeding, not for live search.

### Layer 4 — Mapbox Geocoding API (asynchronous, after debounce)

| File | Role |
| --- | --- |
| `lib/services/geocoding_service.dart` | `GeocodingService.geocodeMultiple(query, limit: 5)` — calls Mapbox `/geocoding/v5/mapbox.places/{query}.json`. |
| `lib/viewmodels/search_viewmodel.dart` | `_scheduleGeocodeSearch()` → 400 ms debounce → `_executeGeocodeSearch()` → `geocodingService.geocodeMultiple()` → `CorridorResolver.resolve()` to map each geocode to a corridor/stage. |
| `lib/services/corridor_resolver.dart` | `resolve()` — checks indexed place first (out-ranks geocode), then corridor-snaps the geocoded coordinate. |

### Entry points (two independent search UIs)

| Screen/File | Data sources |
| --- | --- |
| `lib/widgets/search_overlay.dart` + `SearchViewModel` | Places → stages → Mapbox geocoding (full spec §3 pipeline, minus Firestore wiring). |
| `lib/screens/destination_search_screen.dart` | **Stages only** — precomputed lowercase index of `name + corridor + area + routes`, filtered with `String.contains()`. Places are **not** searched here. |

---

## 3. How each source matches text

### PlaceRegistry (`lib/services/place_registry.dart`, `findMatching()`)

- Case-insensitive (query and names lowercased).
- Exact equality → score **1.0**.
- Substring containment in either direction (`name.contains(query)` or `query.contains(name)`) → score **0.9**.
- Fuzzy: Levenshtein distance ≤ `kLevenshteinTolerance` (= **2**, in `lib/utils/string_match.dart`) → score **0.7**.
- Results sorted by score descending, then `placeId`.
- **No minimum character requirement** — any non-empty query is matched.
- No debounce — synchronous.

### CorridorResolver stage matching (`lib/services/corridor_resolver.dart`)

- `findExactStageMatch()`: case-insensitive exact → contains either direction → Levenshtein ≤ 2 → area contains. Returns the **first** match only.
- `findStagesByName()`: case-insensitive `contains` on `name` or `area` only. **No fuzzy**, no exact preference. Returns all matches.
- **No minimum character requirement.**

### StageDatabase (`lib/data/databases/stage_database.dart`, `searchStages()`)

- Case-insensitive scored match over `stageName`, `area`, `roadName`, `county`, `routesServed`.
- Per word: exact (1.0) → `startsWith` (0.9) → `contains` (0.7) → subsequence fuzzy (> 0.6 fraction × 0.6).
- Score multiplied by `(1.0 + popularityScore * 0.1)`.
- Top 50 returned.
- **No minimum character requirement.**

### SearchEngine (`lib/services/search/search_engine.dart`) — separate, hardcoded lists

- Used by a different code path (not the SearchViewModel overlay). Hardcoded `_nairobiLandmarks`, `_nairobiEstates`, `_nairobiUniversities`, `_nairobiHospitals` lists.
- Matching: exact (1.0) → `startsWith` (0.9) → `contains` (0.7) → subsequence fuzzy > 0.6 × 0.6.
- `getSearchSuggestions()` uses `startsWith` or `contains`, takes top 5.
- **No minimum character requirement.**

### DestinationSearchScreen (`lib/screens/destination_search_screen.dart`)

- Builds one lowercase index string per stage: `name + ' ' + corridor + ' ' + area + ' ' + routes`.
- Filters with `_searchIndex[i].contains(lowerQuery)` — pure substring, no scoring, no fuzzy.
- `_findBestStageForDestination()` tries exact → corridor → routes → area → name contains → corridor contains → area contains, then falls back to the first stage or a synthetic fallback.
- **No minimum character requirement.**

### Debounce

- `SearchViewModel` constructor defaults `debounceMs = 400` (`lib/viewmodels/search_viewmodel.dart` line 25).
- `_scheduleGeocodeSearch()` starts a 400 ms `Timer` before calling Mapbox (line 110-115).
- Local search (`_runLocalSearch()`) runs **synchronously** on every `updateQuery()` call — no debounce, no minimum length.
- Local search is re-run on every keystroke; Mapbox geocoding is debounced to 400 ms.

---

## 4. Exact Mapbox Geocoding request parameters

`lib/services/geocoding_service.dart`, `geocodeMultiple()` (line 103):

```
GET https://api.mapbox.com/geocoding/v5/mapbox.places/{encodedQuery}.json
?proximity=36.8167,-1.2833
&limit=5
&access_token={MAPBOX_TOKEN}
&autocomplete=true
&language=en
&types=place,address,poi,neighborhood
```

| Parameter | Value | Present? |
| --- | --- | --- |
| `proximity` | `36.8167,-1.2833` (Nairobi CBD) — soft bias, ranks nearby higher | **Yes** |
| `limit` | `5` | **Yes** |
| `access_token` | `{MAPBOX_TOKEN}` | **Yes** |
| `autocomplete` | `true` | **Yes** |
| `language` | `en` | **Yes** |
| `types` | `place,address,poi,neighborhood` | **Yes** |
| `bbox` | Not set | **Missing** (intentionally — comment on line 77 says a bbox would hard-restrict and drop edge-of-metro places) |
| `country` | Not set | **Missing** |
| `types` includes `district`/`country`/`postcode` | No | **Missing** (only place/address/poi/neighborhood) |

Reverse geocode (`geocodeReverse()`, line 128) uses: `access_token`, `language=en`, `limit`, `types=place,address,poi,neighborhood` — no `proximity`, no `autocomplete`.

---

## 5. PlaceRegistry contents — count, categories, specific places

### Count and categories

`lib/data/nairobi_places_seed.dart` defines **20** `PlaceRecord`s (`PL0001`–`PL0020`):

| Category | Count | Places |
| --- | --- | --- |
| `area` | 8 | Roysambu, Commercial, Westlands, Eastleigh, Githurai 44, Kasarani, Karen, Kilimani |
| `landmark` | 5 | Two Rivers Mall, Kencom, Odeon Cinema, JKIA, KICC |
| `institution` | 5 | Kenyatta National Hospital, University of Nairobi Main Campus, University of Nairobi Chiromo Campus, Kenyatta University, USIU Africa |
| `building` | 1 | I&M Bank Tower |

All have `source: PlaceSource.contributor`, `confidence: PlaceConfidence.verified`.

### Specific places asked about

| Place | In PlaceRegistry? | Details |
| --- | --- | --- |
| **Kenyatta University** | **Yes** | `PL0006`, type `institution`, aliases `['KU']`, lat `-1.1786`, lng `36.9324`, verified |
| South B | No | Present only in `SearchEngine._nairobiEstates` (hardcoded list, `lib/services/search/search_engine.dart` line 71) — **not** in PlaceRegistry |
| South C | No | Same as South B — hardcoded in SearchEngine only |
| Landimawe | No | Not found anywhere in the local place/stage seed |
| Daystar University | No | Present only in `SearchEngine._nairobiUniversities` (hardcoded, line 84) — **not** in PlaceRegistry |

Note: `SearchEngine` is a separate, parallel search path with its own hardcoded lists. It includes South B, South C, Daystar University, and Kenyatta University — but it is **not** the source used by `SearchViewModel`/`SearchOverlay`.

### Bulk OSM import (added after this audit)

The count and table above describe `lib/data/nairobi_places_seed.dart` alone. At startup `PlacesImportService` now registers an additional 1,894 places from `assets/data/places/places_osm.json` (`source: osmImport`, `confidence: unverified`). That file is generated by `tools/places_import/import_osm_places.py`; its `import_report.md` has the per-category counts and presence checks. South B, South C, Landimawe, Daystar University and Strathmore University now exist in `PlaceRegistry`; Kenyatta University and USIU Africa were already seed records. Seed records stay first in `PlaceRegistry.all`, so exact-name lookups still prefer curated data, and a seed place absorbs the aliases of an OSM feature with the same name.

### Why "kenyatta" may not surface Kenyatta University

1. **PlaceRegistry match works:** `findMatching("kenyatta")` matches Kenyatta University (`"kenyatta university".contains("kenyatta")` → score 0.9), Kenyatta National Hospital (score 0.9), and KICC alias `"kenyatta international convention centre"` (score 0.9). Sorted by `placeId`: PL0003 (Kenyatta National Hospital), PL0006 (Kenyatta University), PL0019 (KICC).
2. **Corridor snap may fail:** `resolvePlace()` then requires a corridor within 400 m and a stage on it. Kenyatta University is ~15 km from CBD; if no corridor passes within 400 m, it resolves to `_noTransitPlace()` with `"No transit data nearby"`. It still appears as a `localPlace` result, but the user may not recognize it as the intended destination.
3. **DestinationSearchScreen never finds it:** That screen only searches stages (name/corridor/area/routes index). Kenyatta University is not a stage (confirmed: `nairobi_stages_seed.dart` contains no "Kenyatta University" — only "Jomo Kenyatta International Airport" at line 358). If the user is typing in that screen, Kenyatta University can never appear.
4. **Mapbox proximity bias:** The geocoding request biases to CBD (`proximity=36.8167,-1.2833`) and limits to 5 results. Kenyatta University is far from CBD, so even if Mapbox returns it, it may rank below closer "kenyatta" matches (e.g. Kenyatta National Hospital, KICC) and fall outside the top 5.

---

## 6. Proposed design: local fuzzy index + alias list + Mapbox fallback

### Design

1. **Unified local fuzzy index** over places and stages: a single in-memory index (e.g. a trigram or n-gram index, or a scored Levenshtein/subsequence matcher) built from `PlaceRegistry.all` + `StageRegistry.all`, including aliases and route numbers. One index, one search call, one ranked result list.
2. **Alias list:** each place/stage carries aliases (`PlaceRecord.aliases`, `StageRecord` alternatives). The index stores every alias as a lookup key pointing back to the canonical entity, so "KU", "TRM", "UoN" resolve without the user typing the full name.
3. **Scoring:** exact > prefix > contains > alias match > fuzzy (Levenshtein ≤ 2 or trigram similarity). Boost by popularity / corridor proximity.
4. **Mapbox autocomplete as fallback only:** when the local index returns few or no results, call Mapbox geocoding (already debounced at 400 ms). Mapbox results are then corridor-snapped via `CorridorResolver.resolve()` as today.
5. **No hardcoded places:** do not add ad-hoc entries to `SearchEngine._nairobiUniversities` etc. All entities come from the indexed place/stage universe (seed + GTFS import + Firestore sync).

### What would need to change

| File | Change |
| --- | --- |
| `lib/services/place_registry.dart` | Add a reusable fuzzy-search method that returns scored matches over name + aliases (already largely exists in `findMatching()`; could be factored into a shared `searchIndex`). |
| `lib/services/stage_registry.dart` / `lib/data/databases/stage_database.dart` | Expose stage search that is consistent with place search (same scoring, same tolerance) so one index can serve both. |
| `lib/services/corridor_resolver.dart` | Add a combined `searchPlacesAndStages(query)` that queries the unified index and returns `SearchResult`s, replacing the separate place-then-stage calls. |
| `lib/viewmodels/search_viewmodel.dart` | `_runLocalSearch()` calls the unified index instead of separate place/stage lookups; keep the 400 ms debounce only for the Mapbox fallback. Remove or wire in `FirestoreService.searchPlaces()` as a layer between local and Mapbox (per spec §3). |
| `lib/services/firestore_service.dart` + `lib/services/database/database_service.dart` | If Firestore is to be part of the overlay pipeline, call `searchPlaces()` from `SearchViewModel` after local matches and before Mapbox (spec §3 order). Currently not wired. |
| `lib/screens/destination_search_screen.dart` | Replace the stage-only `contains()` index with the unified place+stage index so Kenyatta University (a place, not a stage) is findable here too. |
| `lib/widgets/search_overlay.dart` | No UI change required — it already displays `SearchViewModel.results`. May want to show source labels consistently. |
| `lib/data/nairobi_places_seed.dart` | No change needed — Kenyatta University is already present. Future contributors add places via the seed/Firestore pipeline, not hardcoded lists. |
| `test/services/place_registry_test.dart`, `test/services/corridor_resolver_test.dart` (if they exist) / new `test/services/unified_search_index_test.dart` | Add tests for fuzzy matching, alias resolution, scoring, and the "kenyatta" → Kenyatta University case. |

### What this would not require

- No hardcoded place additions.
- No change to `mapbox_maps_flutter` version.
- No change to the Mapbox geocoding request parameters (though adding `country=KE` could be considered to reduce irrelevant results).

---

## 7. What was not proven

- No device was attached; the exact search screen the user is typing into (SearchOverlay vs DestinationSearchScreen) could not be confirmed on-device.
- No actual search logs or runtime traces were captured.
- Whether Firestore community places have been synced into the running app (the `FirestoreService.searchPlaces()` capability exists but is not called from `SearchViewModel`).
- Whether the Mapbox token in the installed APK returns results for "kenyatta" at all.

---

## 8. Resolution (implemented)

The audit above describes the state before the fix. Search now runs through one
index for both entry points:

- `lib/services/unified_search_index.dart` builds `UnifiedSearchIndex` from
  `PlaceRegistry.all` + `StageRegistry.all` (names, aliases, stage full names /
  areas / corridors) once at startup, after the GTFS and OSM imports
  (`lib/main.dart`).
- Match order, case-insensitive: exact name/alias → prefix → every query word
  starts a name word → contains → typo tolerance (1 edit for 4–6 letters,
  2 edits for 7+). Places of type institution, area (neighbourhood) and landmark
  receive a boost over individual stages; user distance is only a tie-breaker,
  never a primary rank.
- `SearchViewModel._runLocalSearch()` uses the index (max 8 results) and keeps
  the 400 ms Mapbox debounce for the fallback only. Mapbox is called only when
  the local index returns fewer than 3 results.
- `DestinationSearchScreen` uses the same index, so places (including Kenyatta
  University, South B, South C, Landimawe and Daystar) and stages both appear.
- The Mapbox fallback now sends `proximity` = the rider's location when known,
  otherwise `36.816700,-1.283300` (Nairobi CBD), plus `country=KE` and
  `limit=8`.
- A place with no matatu corridor within 400 m is still returned and selectable.
  It is labelled **“No matatu route nearby”** and offers Walk and Car actions;
  it is never hidden and never surfaces an error.
- `lib/services/search/search_engine.dart` (the hardcoded-list search) was
  deleted; it had no callers.
- Tests: `test/services/unified_search_index_test.dart` covers "kenyatta" in the
  top 3, "kenyatta u" first, "south b" / "south c" / "landimawe" / "daystar",
  the "kenyata" typo, and "ku" / "uon" alias matches.
