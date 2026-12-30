"""Convert a Project DIME export that you downloaded by hand into a seed file.

Read-only toward DIME: this reads local files and never contacts the site. Keep the export and
the output under data/, which git ignores. Upstream terms apply, so never commit either file.

    python backend/tools/import_dime.py data/DIME-public-export-....zip data/dime_seed.json

The input is the export ZIP, or a folder holding its three CSV files:
  main-projects.csv        Project Code, Title
  project-components.csv   Project ID, Contract ID, Start Latitude, Start Longitude
  contracts.csv            Contract ID, Implementing Office

A project's pin is the centre of its components' start points. Its geofence is --geofence-m, widened
to reach its farthest component, up to --max-geofence-m. Projects without coordinates, or whose
components lie further apart than that, are skipped and counted. Each project credits Project DIME
and the export date, which the web verifier shows next to the source link.
"""

import argparse
import csv
import io
import json
import math
import re
import sys
import zipfile
from collections import Counter, defaultdict
from datetime import date
from pathlib import Path

FILES = {"main": "main-projects.csv", "components": "project-components.csv", "contracts": "contracts.csv"}
# Generous bounds around the Philippines, to catch swapped or zeroed coordinates.
LAT_RANGE = (4.0, 22.0)
LON_RANGE = (116.0, 127.5)
DEFAULT_GEOFENCE_M = 200.0
DEFAULT_MAX_GEOFENCE_M = 1000.0
DEFAULT_SOURCE_URL = "https://www.dime.gov.ph/dashboard?search={contract_id}"
DEFAULT_AGENCY = "Not stated in export"
SOURCE_NAME = "Project DIME, Department of Budget and Management"
EARTH_M_PER_DEG = 111_320


def read_table(text: str) -> tuple[list[dict], date | None]:
    """Rows of one export CSV, and the export date from its 'Generated from ... at 12/30/2026' banner."""
    text = text.lstrip("\ufeff")
    exported = None
    if text.startswith("Generated from"):
        banner, _, text = text.partition("\n")
        if found := re.search(r"\b(\d{1,2})/(\d{1,2})/(\d{4})\b", banner):
            month, day, year = map(int, found.groups())
            exported = date(year, month, day)
    return list(csv.DictReader(io.StringIO(text, newline=""))), exported


def read_export(path: Path) -> dict:
    """The three tables from the export ZIP or a folder of its CSV files, and the export date."""
    if path.is_dir():
        missing = [n for n in FILES.values() if not (path / n).is_file()]
        read = lambda name: (path / name).read_text(encoding="utf-8-sig")  # noqa: E731
    else:
        archive = zipfile.ZipFile(path)
        missing = [n for n in FILES.values() if n not in archive.namelist()]
        read = lambda name: archive.read(name).decode("utf-8-sig")  # noqa: E731
    if missing:
        raise SystemExit(f"{path} lacks {', '.join(missing)}. Export all three column groups from DIME.")
    tables = {key: read_table(read(name)) for key, name in FILES.items()}
    return {key: rows for key, (rows, _) in tables.items()} | {"exported": tables["main"][1]}


def parse_float(value: str | None) -> float | None:
    try:
        number = float((value or "").strip().replace(",", ""))
    except ValueError:
        return None
    return number if math.isfinite(number) else None


def in_philippines(lat: float, lon: float) -> bool:
    return LAT_RANGE[0] <= lat <= LAT_RANGE[1] and LON_RANGE[0] <= lon <= LON_RANGE[1]


def distance_m(a: tuple[float, float], b: tuple[float, float]) -> float:
    """Equirectangular distance, accurate enough over a few kilometres."""
    dlat = (a[0] - b[0]) * EARTH_M_PER_DEG
    dlon = (a[1] - b[1]) * EARTH_M_PER_DEG * math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot(dlat, dlon)


def clean(value: str | None) -> str:
    return " ".join((value or "").split())


def convert(tables: dict, *, geofence_m: float, max_geofence_m: float, source_url: str,
            retrieved: date | None):
    """Seed projects and a Counter of skip reasons."""
    offices = {clean(r.get("Contract ID")): clean(r.get("Implementing Office")) for r in tables["contracts"]}
    points, agencies, bad_points = defaultdict(list), defaultdict(set), Counter()
    for row in tables["components"]:
        project_id = clean(row.get("Project ID"))
        office = offices.get(clean(row.get("Contract ID")))
        if office:
            agencies[project_id].add(office)
        lat, lon = parse_float(row.get("Start Latitude")), parse_float(row.get("Start Longitude"))
        if lat is None or lon is None:
            continue
        if not in_philippines(lat, lon):
            if not in_philippines(lon, lat):
                bad_points[project_id] += 1
                continue
            lat, lon = lon, lat  # columns swapped; the Philippine ranges do not overlap
        points[project_id].append((lat, lon))

    projects, skipped, seen = [], Counter(), set()
    for row in tables["main"]:
        contract_id, name = clean(row.get("Project Code")), clean(row.get("Title"))
        if not contract_id:
            skipped["no project code"] += 1
            continue
        if contract_id in seen:
            skipped["repeated project code"] += 1
            continue
        seen.add(contract_id)
        if not name:
            skipped["no title"] += 1
            continue
        pts = points.get(contract_id)
        if not pts:
            reason = "coordinates outside the Philippines" if bad_points[contract_id] else "no coordinates"
            skipped[reason] += 1
            continue
        centre = (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
        reach = max(distance_m(centre, p) for p in pts)
        if reach > max_geofence_m:
            skipped[f"components more than {max_geofence_m:g} m from their centre"] += 1
            continue
        agency = sorted(agencies[contract_id])
        projects.append({
            "contract_id": contract_id,
            "name": name,
            "agency": "; ".join(agency) or DEFAULT_AGENCY,
            "latitude": round(centre[0], 7),
            "longitude": round(centre[1], 7),
            "geofence_m": float(max(geofence_m, math.ceil(reach))),
            "source_url": source_url.format(contract_id=contract_id),
            "source_name": SOURCE_NAME,
            "source_retrieved": retrieved.isoformat() if retrieved else None,
        })
    return projects, skipped


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("export", type=Path, help="DIME export ZIP, or a folder with its three CSV files")
    parser.add_argument("output", type=Path, help="seed JSON to write, e.g. data/dime_seed.json")
    parser.add_argument("--geofence-m", type=float, default=DEFAULT_GEOFENCE_M,
                        help="smallest geofence radius (default %(default)g)")
    parser.add_argument("--max-geofence-m", type=float, default=DEFAULT_MAX_GEOFENCE_M,
                        help="skip projects whose components need a wider geofence (default %(default)g)")
    parser.add_argument("--source-url", default=DEFAULT_SOURCE_URL,
                        help="attribution link per project; {contract_id} is replaced (default: %(default)s)")
    parser.add_argument("--retrieved", type=date.fromisoformat,
                        help="export date, YYYY-MM-DD (default: read from the export's banner line)")
    args = parser.parse_args(argv)

    if not 0 < args.geofence_m <= args.max_geofence_m:
        parser.error("need 0 < --geofence-m <= --max-geofence-m")
    if "{contract_id}" not in args.source_url:
        parser.error("--source-url must contain {contract_id}")

    tables = read_export(args.export)
    projects, skipped = convert(
        tables, geofence_m=args.geofence_m, max_geofence_m=args.max_geofence_m, source_url=args.source_url,
        retrieved=args.retrieved or tables["exported"],
    )
    if not (args.retrieved or tables["exported"]):
        print("No export date found; pass --retrieved YYYY-MM-DD so pages can show it.", file=sys.stderr)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(projects, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {len(projects)} of {len(tables['main'])} projects to {args.output}", file=sys.stderr)
    for reason, count in skipped.most_common():
        print(f"  skipped {count}: {reason}", file=sys.stderr)
    return 0 if projects else 1


if __name__ == "__main__":
    sys.exit(main())
