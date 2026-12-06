# OSM places import report

- Generated: 2026-12-04T08:58:15+00:00
- Source: OpenStreetMap via `https://overpass-api.de/api/interpreter`
- Licence: Place data © OpenStreetMap contributors (ODbL)
- Bounding box: south -1.45, west 36.65, north -1.1, east 37.1
- Output: `assets/data/places/places_osm.json`

## Pipeline counts

| Step | Count |
| --- | ---: |
| Raw OSM elements returned | 1977 |
| Named features kept | 1977 |
| Same-name clusters within 300 m | 1908 |
| Clusters with >1 merged feature | 59 |
| Extra features folded by merging | 69 |
| Clusters merged into an existing seed place | 14 |
| Imported OSM places written | 1894 |
| Seed places with new aliases | 1 |

## Counts per category (kept features before seed merging)

| Category | Features |
| --- | ---: |
| `aeroway=aerodrome` | 5 |
| `amenity=bus_station` | 111 |
| `amenity=college` | 123 |
| `amenity=hospital` | 325 |
| `amenity=marketplace` | 139 |
| `amenity=university` | 63 |
| `building=hospital` | 17 |
| `building=university` | 12 |
| `leisure=park` | 86 |
| `leisure=stadium` | 18 |
| `place=neighbourhood` | 186 |
| `place=quarter` | 71 |
| `place=suburb` | 112 |
| `place=town` | 21 |
| `place=village` | 56 |
| `railway=station` | 35 |
| `shop=mall` | 163 |
| `tourism=attraction` | 20 |
| `tourism=hotel` | 414 |

## Counts per category (imported OSM places only)

| Category | Imported |
| --- | ---: |
| `aeroway=aerodrome` | 5 |
| `amenity=bus_station` | 104 |
| `amenity=college` | 120 |
| `amenity=hospital` | 314 |
| `amenity=marketplace` | 126 |
| `amenity=university` | 60 |
| `building=hospital` | 17 |
| `building=university` | 11 |
| `leisure=park` | 82 |
| `leisure=stadium` | 17 |
| `place=neighbourhood` | 184 |
| `place=quarter` | 71 |
| `place=suburb` | 106 |
| `place=town` | 17 |
| `place=village` | 52 |
| `railway=station` | 34 |
| `shop=mall` | 150 |
| `tourism=attraction` | 20 |
| `tourism=hotel` | 404 |

Seed-matched features are not duplicated in `places_osm.json`; their aliases are recorded under `seed_aliases` instead.

## Requested presence checks

| Requested place | Status | Name found | Coordinates |
| --- | --- | --- | --- |
| South B | **Present** | South B (osm, place=suburb) | `-1.31417, 36.83767` |
| South C | **Present** | South C (osm, place=suburb) | `-1.31884, 36.82782` |
| Landimawe / Landi Mawe | **Present** | Landimawe (osm, place=quarter) | `-1.29599, 36.83201` |
| Daystar University | **Present** | Daystar University (osm, amenity=university) | `-1.44469, 37.04975` |
| Kenyatta University | **Present** | Kenyatta University (seed, seed) | seed record |
| Strathmore University | **Present** | Strathmore University (osm, amenity=university) | `-1.30980, 36.81449` |
| USIU | **Present** | USIU Africa (seed, seed) | seed record |
| USIU | **Present** | United States International University - Africa (osm, amenity=university) | `-1.21365, 36.87969` |

## Endpoint notes

- https://overpass-api.de/api/interpreter (curl) attempt 1: HTTP 200 in 104.9s

The public `overpass-api.de` endpoint was tried first. When it is at capacity it returns HTTP 502; the script then uses a documented Overpass mirror. Re-run the script to refresh the dataset.
