#!/usr/bin/env python3
"""Import a named-place dataset for Nairobi from OpenStreetMap.

This script is the only source of `assets/data/places/places_osm.json`.
It queries Overpass for the Nairobi metro bounding box, keeps the named
features listed in the import brief, merges same-name features within 300 m,
and folds features that duplicate a hand-curated seed place into that seed
record as extra aliases.

Usage:
    python tools/places_import/import_osm_places.py

The public overpass-api.de instance is tried first. If it is at capacity,
well-known mirrors are tried in order. The report records which endpoint
actually served the data.
"""

from __future__ import annotations

import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SEED_PATH = ROOT / "lib" / "data" / "nairobi_places_seed.dart"
OUT_PATH = ROOT / "assets" / "data" / "places" / "places_osm.json"
REPORT_PATH = Path(__file__).resolve().parent / "import_report.md"

# South, west, north, east — Nairobi metro per the import brief.
BBOX = (-1.45, 36.65, -1.10, 37.10)

OVERPASS_ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://lz4.overpass-api.de/api/interpreter",
    "https://overpass.osm.ch/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]

USER_AGENT = "NaVi-places-import/1.0 (contact: NaVi maintainers)"
REQUEST_TIMEOUT_SECONDS = 300
MERGE_RADIUS_METERS = 300.0
ATTRIBUTION = "Place data © OpenStreetMap contributors (ODbL)"

# Ordered by preference when one OSM element carries more than one of the
# tags we care about (e.g. an amenity=university that is also a
# building=university). Lower index wins.
CATEGORY_RULES = [
    ("amenity", "university", "institution"),
    ("amenity", "college", "institution"),
    ("amenity", "hospital", "institution"),
    ("amenity", "bus_station", "landmark"),
    ("amenity", "marketplace", "landmark"),
    ("railway", "station", "landmark"),
    ("aeroway", "aerodrome", "landmark"),
    ("shop", "mall", "landmark"),
    ("tourism", "attraction", "landmark"),
    ("tourism", "hotel", "landmark"),
    ("leisure", "stadium", "landmark"),
    ("leisure", "park", "landmark"),
    ("place", "suburb", "area"),
    ("place", "neighbourhood", "area"),
    ("place", "quarter", "area"),
    ("place", "town", "area"),
    ("place", "village", "area"),
    ("building", "university", "institution"),
    ("building", "hospital", "institution"),
]

_ALIAS_TAG_KEYS = [
    "name:en",
    "alt_name",
    "short_name",
    "old_name",
    "official_name",
]

_TYPE_ORDER = {"node": 0, "way": 1, "relation": 2}

# Presence checks requested by the import brief. Each entry is
# (display label, [normalised candidate names]).
PRESENCE_TARGETS = [
    ("South B", ["south b"]),
    ("South C", ["south c"]),
    ("Landimawe / Landi Mawe", ["landimawe", "landi mawe"]),
    ("Daystar University", ["daystar university"]),
    ("Kenyatta University", ["kenyatta university"]),
    ("Strathmore University", ["strathmore university"]),
    ("USIU", ["usiu", "usiu africa", "united states international university"]),
]


def log(message: str) -> None:
    print(message, flush=True)


def norm(value: str) -> str:
    """Case/whitespace-insensitive comparison form."""
    return " ".join(value.casefold().split())


def clean(value: str) -> str:
    return " ".join(str(value).split())


def build_overpass_query() -> str:
    south, west, north, east = BBOX
    bbox = f"{south},{west},{north},{east}"
    clauses = []
    for key, value, _ in CATEGORY_RULES:
        clauses.append(
            f'  nwr["{key}"="{value}"]["name"]({bbox});'
        )
    body = "\n".join(clauses)
    return (
        "[out:json][timeout:300];\n"
        "(\n"
        f"{body}\n"
        ");\n"
        "out center;\n"
    )


def _fetch_with_curl(endpoint: str, query: str) -> bytes:
    """POST the query through the system curl.

    Overpass is used through curl where available because a stock Windows
    Python install can carry an expired CA bundle (`CERTIFICATE_VERIFY_FAILED`)
    while curl uses the OS trust store. The query is handed over in a temp file
    so quoting rules never mangle Overpass QL.
    """
    curl = shutil.which("curl")
    if curl is None:
        raise RuntimeError("curl not found on PATH")

    handle, query_path = tempfile.mkstemp(suffix=".overpassql")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as stream:
            stream.write(query)
        completed = subprocess.run(
            [
                curl,
                "--silent",
                "--show-error",
                "--location",
                "--max-time",
                str(REQUEST_TIMEOUT_SECONDS),
                "--user-agent",
                USER_AGENT,
                "--request",
                "POST",
                "--data-urlencode",
                f"data@{query_path}",
                endpoint,
            ],
            capture_output=True,
            timeout=REQUEST_TIMEOUT_SECONDS + 30,
        )
    finally:
        Path(query_path).unlink(missing_ok=True)

    if completed.returncode != 0:
        stderr = completed.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"curl exit {completed.returncode}: {stderr}")
    return completed.stdout


def _fetch_with_urllib(endpoint: str, query: str) -> bytes:
    payload = urllib.parse.urlencode({"data": query}).encode("utf-8")
    request = urllib.request.Request(
        endpoint,
        data=payload,
        headers={
            "User-Agent": USER_AGENT,
            "Content-Type": "application/x-www-form-urlencoded",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
        return response.read()


def fetch_overpass(query: str) -> tuple[dict, str, list[str]]:
    attempts: list[str] = []
    last_error = "no endpoint attempted"
    use_curl = shutil.which("curl") is not None

    for endpoint in OVERPASS_ENDPOINTS:
        # Primary gets two quick attempts; mirrors get one each. A capacity
        # 502 almost never clears within a short retry, so do not stall.
        tries = 2 if endpoint == OVERPASS_ENDPOINTS[0] else 1
        for attempt in range(1, tries + 1):
            started = time.monotonic()
            transport = "curl" if use_curl else "urllib"
            log(
                f"[places] querying {endpoint} via {transport} "
                f"(attempt {attempt}/{tries})"
            )
            try:
                body = (
                    _fetch_with_curl(endpoint, query)
                    if use_curl
                    else _fetch_with_urllib(endpoint, query)
                )
                data = json.loads(body.decode("utf-8"))
                elapsed = time.monotonic() - started
                attempts.append(
                    f"{endpoint} ({transport}) attempt {attempt}: "
                    f"HTTP 200 in {elapsed:.1f}s"
                )
                log(
                    f"[places] got {len(data.get('elements', []))} elements "
                    f"from {endpoint} in {elapsed:.1f}s"
                )
                return data, endpoint, attempts
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode("utf-8", errors="replace")
                summary = " ".join(detail.split())[:160]
                attempts.append(
                    f"{endpoint} ({transport}) attempt {attempt}: "
                    f"HTTP {exc.code} {summary}"
                )
                last_error = f"HTTP {exc.code} from {endpoint}: {summary}"
                log(f"[places] {last_error}")
                if exc.code in (429, 504):
                    time.sleep(5 * attempt)
            except (urllib.error.URLError, TimeoutError, OSError, RuntimeError) as exc:
                attempts.append(
                    f"{endpoint} ({transport}) attempt {attempt}: {exc}"
                )
                last_error = f"{type(exc).__name__} from {endpoint}: {exc}"
                log(f"[places] {last_error}")
            except json.JSONDecodeError:
                # Overpass returns an HTML error page for capacity and runtime
                # failures; keep a snippet so the report explains what happened.
                snippet = " ".join(
                    body.decode("utf-8", errors="replace").split()
                )[:200]
                attempts.append(
                    f"{endpoint} ({transport}) attempt {attempt}: "
                    f"non-JSON response: {snippet}"
                )
                last_error = f"non-JSON response from {endpoint}: {snippet}"
                log(f"[places] {last_error}")

            if attempt < tries:
                # Capacity 502s are transient; give the server a moment.
                time.sleep(10 * attempt)

    raise SystemExit(
        "Could not fetch places from any Overpass endpoint.\n"
        f"Last error: {last_error}\n"
        "Attempts:\n  " + "\n  ".join(attempts)
    )


def categorize(tags: dict) -> tuple[str, str, int] | None:
    """Return (category label, PlaceRecord type, priority) or None."""
    for index, (key, value, place_type) in enumerate(CATEGORY_RULES):
        if tags.get(key) == value:
            return f"{key}={value}", place_type, index
    return None


def extract_aliases(tags: dict, name: str) -> list[str]:
    aliases: list[str] = []
    seen = {norm(name)}
    for key in _ALIAS_TAG_KEYS:
        raw = tags.get(key)
        if not raw:
            continue
        for part in str(raw).split(";"):
            alias = clean(part)
            key_norm = norm(alias)
            if alias and key_norm not in seen:
                seen.add(key_norm)
                aliases.append(alias)
    return aliases


def haversine_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    radius = 6_371_000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lon2 - lon1)
    a = (
        math.sin(d_phi / 2) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2) ** 2
    )
    return 2 * radius * math.asin(math.sqrt(a))


def feature_from_element(element: dict) -> dict | None:
    tags = element.get("tags") or {}
    name = clean(tags.get("name", ""))
    if not name:
        return None

    category_info = categorize(tags)
    if category_info is None:
        return None
    category, place_type, priority = category_info

    if element.get("type") == "node":
        lat = element.get("lat")
        lon = element.get("lon")
    else:
        center = element.get("center") or {}
        lat = center.get("lat")
        lon = center.get("lon")
    if lat is None or lon is None:
        return None

    osm_type = str(element.get("type"))
    osm_numeric_id = element.get("id")
    return {
        "osm_id": f"{osm_type}/{osm_numeric_id}",
        "osm_type": osm_type,
        "osm_numeric_id": int(osm_numeric_id),
        "name": name,
        "aliases": extract_aliases(tags, name),
        "category": category,
        "type": place_type,
        "priority": priority,
        "lat": float(lat),
        "lng": float(lon),
    }


def merge_same_name_clusters(features: list[dict]) -> list[dict]:
    """Merge features with the same name that are within 300 m of each other."""
    by_name: dict[str, list[dict]] = {}
    for feature in features:
        by_name.setdefault(norm(feature["name"]), []).append(feature)

    clusters: list[dict] = []
    for group in by_name.values():
        parent = list(range(len(group)))

        def find(i: int) -> int:
            while parent[i] != i:
                parent[i] = parent[parent[i]]
                i = parent[i]
            return i

        def union(i: int, j: int) -> None:
            root_i, root_j = find(i), find(j)
            if root_i != root_j:
                parent[root_j] = root_i

        for i in range(len(group)):
            for j in range(i + 1, len(group)):
                a, b = group[i], group[j]
                if (
                    haversine_meters(a["lat"], a["lng"], b["lat"], b["lng"])
                    <= MERGE_RADIUS_METERS
                ):
                    union(i, j)

        buckets: dict[int, list[dict]] = {}
        for index, feature in enumerate(group):
            buckets.setdefault(find(index), []).append(feature)

        for bucket in buckets.values():
            bucket.sort(
                key=lambda f: (
                    f["priority"],
                    _TYPE_ORDER.get(f["osm_type"], 9),
                    f["osm_numeric_id"],
                )
            )
            canonical = bucket[0]
            aliases: list[str] = []
            seen = {norm(canonical["name"])}
            for feature in bucket:
                for alias in feature["aliases"]:
                    key = norm(alias)
                    if key and key not in seen:
                        seen.add(key)
                        aliases.append(alias)
            clusters.append(
                {
                    "osm_id": canonical["osm_id"],
                    "osm_ids": [f["osm_id"] for f in bucket],
                    "merged_count": len(bucket),
                    "name": canonical["name"],
                    "aliases": aliases,
                    "category": canonical["category"],
                    "type": canonical["type"],
                    "priority": canonical["priority"],
                    "lat": canonical["lat"],
                    "lng": canonical["lng"],
                }
            )

    clusters.sort(key=lambda c: (norm(c["name"]), c["osm_id"]))
    return clusters


def load_seed_places() -> list[dict]:
    text = SEED_PATH.read_text(encoding="utf-8")
    blocks = re.findall(r"PlaceRecord\((.*?)\n  \),", text, flags=re.S)
    seeds: list[dict] = []
    for block in blocks:
        place_id = re.search(r"placeId:\s*'([^']+)'", block)
        name = re.search(r"name:\s*'([^']+)'", block)
        aliases_match = re.search(r"aliases:\s*\[(.*?)\]", block, flags=re.S)
        if not place_id or not name:
            continue
        aliases = (
            re.findall(r"'([^']*)'", aliases_match.group(1))
            if aliases_match
            else []
        )
        seeds.append(
            {
                "place_id": place_id.group(1),
                "name": name.group(1),
                "aliases": aliases,
            }
        )
    if not seeds:
        raise SystemExit(f"Could not parse any PlaceRecord entries from {SEED_PATH}")
    return seeds


def load_existing_ids() -> dict[str, str]:
    if not OUT_PATH.exists():
        return {}
    try:
        existing = json.loads(OUT_PATH.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    return {
        place["osm_id"]: place["place_id"]
        for place in existing.get("places", [])
        if place.get("osm_id") and place.get("place_id")
    }


def max_numeric_place_id(seed_places: list[dict], existing: dict[str, str]) -> int:
    highest = 0
    for value in [p["place_id"] for p in seed_places] + list(existing.values()):
        match = re.fullmatch(r"PL(\d+)", value)
        if match:
            highest = max(highest, int(match.group(1)))
    return highest


def assign_place_ids(
    clusters: list[dict], seed_places: list[dict], existing_ids: dict[str, str]
) -> None:
    next_number = max_numeric_place_id(seed_places, existing_ids) + 1
    used = set(existing_ids.values()) | {p["place_id"] for p in seed_places}
    for cluster in clusters:
        existing = existing_ids.get(cluster["osm_id"])
        if existing:
            cluster["place_id"] = existing
            continue
        while f"PL{next_number:04d}" in used:
            next_number += 1
        cluster["place_id"] = f"PL{next_number:04d}"
        used.add(cluster["place_id"])
        next_number += 1


def build_dataset(
    raw_elements: int,
    features: list[dict],
    clusters: list[dict],
    seed_places: list[dict],
    endpoint: str,
    attempts: list[str],
) -> tuple[dict, dict]:
    seed_by_name = {norm(place["name"]): place for place in seed_places}
    seed_aliases: dict[str, set[str]] = {}
    imported: list[dict] = []
    merged_into_seed = 0

    for cluster in clusters:
        seed = seed_by_name.get(norm(cluster["name"]))
        if seed is not None:
            merged_into_seed += 1
            extras = seed_aliases.setdefault(seed["place_id"], set())
            seed_alias_names = {norm(alias) for alias in seed["aliases"]}
            for alias in cluster["aliases"]:
                if norm(alias) not in seed_alias_names:
                    extras.add(alias)
            continue

        imported.append(
            {
                "place_id": cluster["place_id"],
                "osm_id": cluster["osm_id"],
                "osm_ids": cluster["osm_ids"],
                "name": cluster["name"],
                "aliases": cluster["aliases"],
                "category": cluster["category"],
                "type": cluster["type"],
                "lat": round(cluster["lat"], 7),
                "lng": round(cluster["lng"], 7),
            }
        )

    document = {
        "source": "OpenStreetMap",
        "license": "ODbL",
        "attribution": ATTRIBUTION,
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "bbox": {
            "south": BBOX[0],
            "west": BBOX[1],
            "north": BBOX[2],
            "east": BBOX[3],
        },
        "overpass_endpoint": endpoint,
        "seed_aliases": {
            place_id: sorted(aliases, key=str.casefold)
            for place_id, aliases in sorted(seed_aliases.items())
            if aliases
        },
        "places": imported,
    }

    stats = {
        "raw_elements": raw_elements,
        "named_features": len(features),
        "clusters": len(clusters),
        "merged_into_seed": merged_into_seed,
        "imported": len(imported),
        "attempts": attempts,
    }
    return document, stats


def all_searchable_entries(
    seed_places: list[dict], document: dict
) -> list[dict]:
    entries: list[dict] = []
    for place in seed_places:
        entries.append(
            {
                "name": place["name"],
                "aliases": place["aliases"],
                "source": "seed",
                "category": "seed",
                "lat": None,
                "lng": None,
                "place_id": place["place_id"],
            }
        )
    for place in document["places"]:
        entries.append(
            {
                "name": place["name"],
                "aliases": place["aliases"],
                "source": "osm",
                "category": place["category"],
                "lat": place["lat"],
                "lng": place["lng"],
                "place_id": place["place_id"],
            }
        )
    return entries


def presence_rows(seed_places: list[dict], document: dict) -> list[str]:
    entries = all_searchable_entries(seed_places, document)
    rows = []
    for label, candidates in PRESENCE_TARGETS:
        candidate_set = {norm(c) for c in candidates}
        matches = []
        for entry in entries:
            names = [entry["name"], *entry["aliases"]]
            if any(norm(name) in candidate_set for name in names):
                matches.append(entry)

        if not matches:
            rows.append(f"| **{label}** | **Missing** | — | — |")
            continue

        # Report every match, but keep the table compact: one line per source.
        seen = set()
        for entry in matches:
            key = (entry["source"], entry["place_id"])
            if key in seen:
                continue
            seen.add(key)
            location = (
                f"`{entry['lat']:.5f}, {entry['lng']:.5f}`"
                if entry["lat"] is not None
                else "seed record"
            )
            rows.append(
                f"| {label} | **Present** | {entry['name']} "
                f"({entry['source']}, {entry['category']}) | {location} |"
            )
    return rows


def write_report(
    document: dict,
    stats: dict,
    seed_places: list[dict],
    features: list[dict],
    clusters: list[dict],
) -> None:
    imported = document["places"]
    category_counts = Counter(place["category"] for place in imported)
    total_by_category = Counter(feature["category"] for feature in features)
    merged_count = sum(1 for cluster in clusters if cluster["merged_count"] > 1)
    extra_merged_features = sum(
        cluster["merged_count"] - 1 for cluster in clusters if cluster["merged_count"] > 1
    )

    lines = [
        "# OSM places import report",
        "",
        f"- Generated: {document['generated_at']}",
        f"- Source: OpenStreetMap via `{document['overpass_endpoint']}`",
        f"- Licence: {document['attribution']}",
        f"- Bounding box: south {BBOX[0]}, west {BBOX[1]}, north {BBOX[2]}, east {BBOX[3]}",
        f"- Output: `{OUT_PATH.relative_to(ROOT).as_posix()}`",
        "",
        "## Pipeline counts",
        "",
        "| Step | Count |",
        "| --- | ---: |",
        f"| Raw OSM elements returned | {stats['raw_elements']} |",
        f"| Named features kept | {stats['named_features']} |",
        f"| Same-name clusters within 300 m | {stats['clusters']} |",
        f"| Clusters with >1 merged feature | {merged_count} |",
        f"| Extra features folded by merging | {extra_merged_features} |",
        f"| Clusters merged into an existing seed place | {stats['merged_into_seed']} |",
        f"| Imported OSM places written | {stats['imported']} |",
        f"| Seed places with new aliases | {len(document['seed_aliases'])} |",
        "",
        "## Counts per category (kept features before seed merging)",
        "",
        "| Category | Features |",
        "| --- | ---: |",
    ]
    for category in sorted(total_by_category):
        lines.append(f"| `{category}` | {total_by_category[category]} |")
    lines.extend(
        [
            "",
            "## Counts per category (imported OSM places only)",
            "",
            "| Category | Imported |",
            "| --- | ---: |",
        ]
    )
    for category in sorted(category_counts):
        lines.append(f"| `{category}` | {category_counts[category]} |")
    lines.extend(
        [
            "",
            "Seed-matched features are not duplicated in `places_osm.json`; their "
            "aliases are recorded under `seed_aliases` instead.",
            "",
            "## Requested presence checks",
            "",
            "| Requested place | Status | Name found | Coordinates |",
            "| --- | --- | --- | --- |",
        ]
    )
    lines.extend(presence_rows(seed_places, document))
    lines.extend(
        [
            "",
            "## Endpoint notes",
            "",
        ]
    )
    for attempt in stats["attempts"]:
        lines.append(f"- {attempt}")
    lines.extend(
        [
            "",
            "The public `overpass-api.de` endpoint was tried first. When it is at "
            "capacity it returns HTTP 502; the script then uses a documented "
            "Overpass mirror. Re-run the script to refresh the dataset.",
            "",
        ]
    )
    REPORT_PATH.write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    query = build_overpass_query()
    data, endpoint, attempts = fetch_overpass(query)
    elements = data.get("elements", [])

    features = []
    for element in elements:
        feature = feature_from_element(element)
        if feature is not None:
            features.append(feature)

    clusters = merge_same_name_clusters(features)
    seed_places = load_seed_places()
    existing_ids = load_existing_ids()
    assign_place_ids(clusters, seed_places, existing_ids)

    document, stats = build_dataset(
        raw_elements=len(elements),
        features=features,
        clusters=clusters,
        seed_places=seed_places,
        endpoint=endpoint,
        attempts=attempts,
    )

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(
        json.dumps(document, ensure_ascii=False, indent=2, sort_keys=False) + "\n",
        encoding="utf-8",
    )
    write_report(document, stats, seed_places, features, clusters)

    size_mb = OUT_PATH.stat().st_size / (1024 * 1024)
    log(
        f"[places] wrote {stats['imported']} imported places "
        f"({size_mb:.2f} MB) and {len(document['seed_aliases'])} seed alias sets"
    )
    log(f"[places] report: {REPORT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
