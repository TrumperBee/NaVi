# OSM places import

Generates `assets/data/places/places_osm.json`, the bulk named-place layer that
`PlacesImportService` loads into `PlaceRegistry` at startup.

## Run

```bash
python tools/places_import/import_osm_places.py
```

The script downloads from the Overpass API, so it needs network access and a few
minutes. It writes both the asset and `import_report.md` next to this file. Do
not hand-edit `places_osm.json` — re-run the script instead.

## What it keeps

Bounding box (Nairobi metro): south `-1.45`, west `36.65`, north `-1.10`,
east `37.10`.

| Tag | Category |
| --- | --- |
| `place=suburb`, `neighbourhood`, `quarter`, `town`, `village` | area |
| `amenity=university`, `college`, `hospital` | institution |
| `building=university`, `building=hospital` (named only) | institution |
| `amenity=marketplace`, `bus_station` | landmark |
| `shop=mall`, `aeroway=aerodrome`, `railway=station` | landmark |
| `leisure=park`, `stadium` | landmark |
| `tourism=attraction`, `hotel` | landmark |

For each named feature the script stores name, aliases (`name:en`, `alt_name`,
`short_name`, `old_name`, `official_name`), category, coordinates (ways and
relations use their centre) and the OSM id. Unnamed features are dropped.

## Merging

- Features with the same name within 300 m of each other collapse into one
  place, keeping the highest-priority category and unioning their aliases.
- If a feature shares a name with a `nairobi_places_seed.dart` place, the seed
  entry stays canonical; the feature's extra names are written under
  `seed_aliases` and merged into that seed record at load time.

Place ids continue the spec §4 `PL####` sequence after the seed (`PL0021`+).
Ids already present in an existing `places_osm.json` are reused, so re-running
the script does not renumber places.

## Endpoints

`overpass-api.de` is tried first, then `lz4.overpass-api.de`,
`overpass.osm.ch` and `overpass.kumi.systems`. Public instances frequently
return HTTP 502 "at capacity" or a brief database-rebuild error; the script
retries with backoff and moves down the list. The report records which endpoint
served the run. Requests are sent with `curl` when available because a stock
Windows Python install can carry an expired CA bundle.

## Licence

Place data © OpenStreetMap contributors, available under the
[Open Database License (ODbL)](https://www.openstreetmap.org/copyright). The app
shows this attribution in Settings → About.
