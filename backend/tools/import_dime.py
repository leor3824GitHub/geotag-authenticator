"""Convert a Project DIME export that you downloaded by hand into a seed file.

Read-only toward DIME: this reads local files and never contacts the site. Keep the export and
the output under data/, which git ignores. Upstream terms apply, so never commit either file.

    python backend/tools/import_dime.py data/DIME-public-export-....zip data/dime_seed.json

The input is the export ZIP, or a folder holding its three CSV files:
  main-projects.csv        Project Code, Title
  project-components.csv   Project ID, Contract ID, Start Latitude, Start Longitude, Infra Type, Region,
                           Province, Legislative District, Municipality/City
  contracts.csv            Contract ID, Implementing Office, Contract Status, As of Date, Contract Cost,
                           target and actual dates

A file that lacks one of these columns stops the import, so that a renamed column is never read as
blank. When no project converts, the output is not written, which keeps the previous seed file.

Before an existing output is replaced, the new projects are compared with it by project code. The
differences are summarized, and listed in full beside the output as <name>.changes.json. The report
informs only: the new export is written as it is.

Contractor names are left out on purpose, because some can identify a person. The export's allotment,
obligation and disbursement are left out because they are always 0.00.

The project code becomes contract_id, and the contract ID becomes source_contract_id. Lookups accept
either, so an ID that is both stops the import.

A project's pin is the centre of its components' start points. Its geofence is --geofence-m, widened
to reach its farthest component, up to --max-geofence-m. Projects without usable
coordinates, or whose components lie further apart than that, get no pin and a location_note.

DIME places some projects at the district office instead of the site. So a pin is dropped as "doubtful" when:
  - it is over 1 km from coordinates written in the project's title,
  - it has at least 3 pins of other contracts within 50 m, unless its title's coordinates agree, or
  - the project is in wrong_pins.csv, the list of pins that people reported.
A project with no usable coordinates of its own takes those in its title, marked "from_title".

Each project credits Project DIME
and the export date, which the web verifier shows next to the source link.
"""

import argparse
import csv
import io
import json
import math
import os
import re
import sys
import unicodedata
import zipfile
from collections import Counter, defaultdict
from datetime import date, datetime
from itertools import islice
from pathlib import Path

FILES = {"main": "main-projects.csv", "components": "project-components.csv", "contracts": "contracts.csv"}
COLUMNS = {
    "main": ("Project Code", "Title"),
    "components": ("Project ID", "Contract ID", "Start Latitude", "Start Longitude", "Infra Type", "Region",
                   "Province", "Legislative District", "Municipality/City"),
    "contracts": ("Contract ID", "Implementing Office", "Contract Status", "As of Date", "Contract Cost",
                  "Target Start Date", "Target End Date", "Actual Start Date", "Actual End Date"),
}
# Generous bounds around the Philippines, to catch swapped or zeroed coordinates.
LAT_RANGE = (4.0, 22.0)
LON_RANGE = (116.0, 127.5)
DEFAULT_GEOFENCE_M = 200.0
DEFAULT_MAX_GEOFENCE_M = 1000.0
DEFAULT_SOURCE_URL = "https://www.dime.gov.ph/dashboard?search={contract_id}"
MAX_TITLE_GAP_M = 1000.0
CROWD_RADIUS_M = 50.0
CROWD_NEIGHBOURS = 3
WRONG_PINS = Path(__file__).with_name("wrong_pins.csv")
TITLE_POINT = re.compile(r"(?<![\d.])(\d{1,2}\.\d{3,})\D{1,6}(1[12]\d\.\d{3,})(?!\d)")
DEFAULT_AGENCY = "Not stated in export"
SOURCE_NAME = "Project DIME, Department of Budget and Management"
EARTH_M_PER_DEG = 111_320
MAX_PINS_PER_CELL = 200  # in about 110 m; more would take long to compare
MAX_COLUMNS = 100
MAX_FIELD = 2000  # characters; the longest in a real export is about 560
MAX_COST = 1e12  # the database keeps 15 digits, so a larger cost with centavos would not read back the same
MAX_RELATED = 20  # projects listed as sharing a name or pin


class ExportError(ValueError):
    """The export cannot be used. The message is for the person who supplied it."""


def read_table(text: str, needed: tuple[str, ...], max_rows: int | None = None) -> tuple[list[dict], date | None, list[str]]:
    """The needed columns of one export CSV, all its column names, and the export date from its 'Generated from ... at 12/30/2026' banner."""
    text = text.lstrip("\ufeff")
    if "\0" in text:
        raise ExportError("A file in the export holds NUL characters, which text never has.")
    exported = None
    if text.startswith("Generated from"):
        banner, _, text = text.partition("\n")
        if found := re.search(r"\b(\d{1,2})/(\d{1,2})/(\d{4})\b", banner):
            month, day, year = map(int, found.groups())
            exported = date(year, month, day)
    reader = csv.DictReader(io.StringIO(text, newline=""))
    names = list(reader.fieldnames or ())
    if len(names) > MAX_COLUMNS:  # each row gets a value for every column, however short the row is
        raise ExportError(f"A file in the export has more than {MAX_COLUMNS} columns.")
    rows = [{name: row.get(name) for name in needed} for row in islice(reader, max_rows and max_rows + 1)]
    if max_rows and len(rows) > max_rows:
        raise ExportError(f"A file in the export has more than {max_rows:,} rows.")
    # Many projects can share one row's text, so a long field would grow far beyond the file's size.
    if any(len(value or "") > MAX_FIELD for row in rows for value in row.values()):
        raise ExportError(f"A field in the export has more than {MAX_FIELD:,} characters.")
    return rows, exported, names


def read_member(archive: zipfile.ZipFile, name: str, max_bytes: int | None) -> str:
    if archive.getinfo(name).compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        raise ExportError(f"{name} is packed in a way that DIME does not use.")
    with archive.open(name) as file:  # the size that a ZIP states can be false, so count what comes out
        data = file.read(-1 if max_bytes is None else max_bytes + 1)
    if max_bytes is not None and len(data) > max_bytes:
        raise ExportError("The export is too large once unpacked.")
    return data.decode("utf-8-sig")


def read_export(path, *, max_bytes: int | None = None, max_rows: int | None = None) -> dict:
    """The three tables from the export ZIP (a path or open file) or a folder of its CSV files, and the export date.

    Set the limits, which apply to each file, for exports from other people.
    """
    if isinstance(path, Path) and path.is_dir():
        missing = [n for n in FILES.values() if not (path / n).is_file()]
        read = lambda name: (path / name).read_text(encoding="utf-8-sig")  # noqa: E731
    else:
        archive = zipfile.ZipFile(path)
        missing = [n for n in FILES.values() if n not in archive.namelist()]
        read = lambda name: read_member(archive, name, max_bytes)  # noqa: E731
    if missing:
        raise ExportError(f"The export lacks {', '.join(missing)}. Export all three column groups from DIME.")
    tables = {key: read_table(read(name), COLUMNS[key], max_rows) for key, name in FILES.items()}
    lacking = [
        f"{FILES[key]} lacks the column(s) {', '.join(absent)}"
        for key, (_, _, columns) in tables.items()
        if (absent := [c for c in COLUMNS[key] if c not in columns])
    ]
    if lacking:
        raise ExportError(f"{'; '.join(lacking)}. Nothing was changed.")
    return {key: rows for key, (rows, _, _) in tables.items()} | {"exported": tables["main"][1]}


def parse_float(value: str | None) -> float | None:
    try:
        number = float((value or "").strip().replace(",", ""))
    except ValueError:
        return None
    return number if math.isfinite(number) else None


def parse_date(value: str | None) -> str | None:
    """ISO form of a date such as 'July 9, 2026'."""
    try:
        return datetime.strptime(clean(value), "%B %d, %Y").date().isoformat()
    except ValueError:
        return None


def contract_details(row: dict) -> dict:
    cost = parse_float(row.get("Contract Cost"))
    if cost and cost > MAX_COST:
        raise ExportError(f"A contract cost is larger than {MAX_COST:,.0f}.")
    cost = cost and round(cost, 2)
    return {
        "contract_status": clean(row.get("Contract Status")) or None,
        "status_as_of": parse_date(row.get("As of Date")),
        "contract_cost": cost if cost and cost > 0 else None,
        "target_start": parse_date(row.get("Target Start Date")),
        "target_end": parse_date(row.get("Target End Date")),
        "actual_start": parse_date(row.get("Actual Start Date")),
        "actual_end": parse_date(row.get("Actual End Date")),
    }


def in_philippines(lat: float, lon: float) -> bool:
    return LAT_RANGE[0] <= lat <= LAT_RANGE[1] and LON_RANGE[0] <= lon <= LON_RANGE[1]


def distance_m(a: tuple[float, float], b: tuple[float, float]) -> float:
    """Equirectangular distance, accurate enough over a few kilometres."""
    dlat = (a[0] - b[0]) * EARTH_M_PER_DEG
    dlon = (a[1] - b[1]) * EARTH_M_PER_DEG * math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot(dlat, dlon)


def title_point(title: str) -> tuple[float, float] | None:
    """Coordinates written in a title, such as '..., Butuan City, 8.898714, 125.582336'."""
    found = TITLE_POINT.search(title)
    if not found:
        return None
    point = float(found[1]), float(found[2])
    return point if in_philippines(*point) else None


def crowded(pins: dict[str, tuple[float, float]], contract_ids: dict[str, set]) -> set[str]:
    """Projects whose pin has several pins of other contracts right beside it, as at an office."""
    # Grouped by contract, so that the many pins of one contract are skipped together.
    cells = defaultdict(lambda: defaultdict(list))
    cell = lambda pin: (math.floor(pin[0] * 1000), math.floor(pin[1] * 1000))  # noqa: E731 - about 110 m
    for code, pin in pins.items():
        cells[cell(pin)][frozenset(contract_ids[code])].append(code)
    if any(sum(map(len, groups.values())) > MAX_PINS_PER_CELL for groups in cells.values()):
        raise ExportError(f"More than {MAX_PINS_PER_CELL} projects are in one spot, so the pins cannot be right.")
    found = set()
    for code, pin in pins.items():
        row, column = cell(pin)
        neighbours = (
            other for r in (row - 1, row, row + 1) for c in (column - 1, column, column + 1)
            for ids, others in cells.get((r, c), {}).items() if ids.isdisjoint(contract_ids[code])
            for other in others if other != code and distance_m(pin, pins[other]) <= CROWD_RADIUS_M
        )
        if len(list(islice(neighbours, CROWD_NEIGHBOURS))) == CROWD_NEIGHBOURS:
            found.add(code)
    return found


def read_wrong_pins(path: Path) -> set[str]:
    with path.open(encoding="utf-8-sig", newline="") as file:
        return {clean(row["project_code"]) for row in csv.DictReader(file)} - {""}


def clean(value: str | None) -> str:
    """One line of text, without the invisible characters that can hide or reorder what it says."""
    text = " ".join((value or "").split())
    if text.isprintable():
        return text
    return " ".join("".join(c for c in text if unicodedata.category(c) not in ("Cc", "Cf")).split())


def check_ids(incoming: list[dict], current: list[dict]) -> None:
    """Refuse IDs that would make a lookup, which accepts either kind in any case, mean two things."""
    codes = {}
    for p in [*current, *incoming]:
        code = p["contract_id"]
        if codes.setdefault(code.upper(), code) != code:
            raise ExportError(f"Project codes that differ only in upper and lower case: {code}")
    for p in [*current, *incoming]:
        if (p["source_contract_id"] or "").upper() in codes:
            raise ExportError(f"Used as both a project code and a contract ID: {p['source_contract_id']}")


def compare(current: list[dict], incoming: list[dict]) -> dict:
    """What `incoming` would change in `current`, matching projects by project code.

    A shared name or pin does not make two projects one, so it only flags a new project. The export
    date differs between any two exports, so it does not count as a change.
    """
    old = {p["contract_id"]: p for p in current}
    pin = lambda p: None if p.get("latitude") is None else (p["latitude"], p.get("longitude"))  # noqa: E731
    names, pins = defaultdict(set), defaultdict(set)
    for p in [*current, *incoming]:
        names[p["name"].casefold()].add(p["contract_id"])
        if pin(p):
            pins[pin(p)].add(p["contract_id"])
    # One more than is listed, because a project does not count as its own match.
    names, pins = ({key: sorted(codes)[:MAX_RELATED + 1] for key, codes in found.items()} for found in (names, pins))
    others = lambda codes, code: [c for c in codes if c != code][:MAX_RELATED]  # noqa: E731

    report = {"added": [], "changed": [], "unchanged": 0, "older": [], "flagged": [],
              "not_in_export": sorted(old.keys() - {p["contract_id"] for p in incoming})}
    for p in incoming:
        code = p["contract_id"]
        before = old.get(code)
        if before is None:
            report["added"].append(code)
            same = {"name": others(names[p["name"].casefold()], code), "pin": others(pins.get(pin(p), ()), code)}
            if any(same.values()):
                report["flagged"].append({"contract_id": code} | {f"same_{k}": v for k, v in same.items() if v})
            continue
        if (p.get("source_retrieved") or "9999") < (before.get("source_retrieved") or ""):
            report["older"].append(code)
        fields = {
            key: [before.get(key), p.get(key)]
            for key in sorted((before.keys() | p.keys()) - {"source_retrieved"})
            if before.get(key) != p.get(key)
        }
        if fields:
            report["changed"].append({"contract_id": code, "pin_moved": pin(before) != pin(p), "fields": fields})
        else:
            report["unchanged"] += 1
    report["changed"].sort(key=lambda c: not c["pin_moved"])  # moved pins first: they can change statuses
    return report


def report_changes(output: Path, projects: list[dict]) -> None:
    """Summarize how `projects` differ from the seed file at `output`, and list it all beside that file."""
    try:
        current = json.loads(output.read_text(encoding="utf-8"))
        report = compare(current, projects)
    except FileNotFoundError:
        return
    except (ValueError, KeyError, TypeError, AttributeError):
        print(f"Could not read the previous {output}, so changes are not listed.", file=sys.stderr)
        return
    moved = sum(c["pin_moved"] for c in report["changed"])
    print(f"Compared with the previous file: {len(report['added'])} added, {len(report['changed'])} changed "
          f"({moved} with a moved pin), {report['unchanged']} unchanged, "
          f"{len(report['not_in_export'])} not in this export", file=sys.stderr)
    if report["older"]:
        print(f"  check: {len(report['older'])} come from an older export than the previous file", file=sys.stderr)
    if report["flagged"]:
        print(f"  check: {len(report['flagged'])} new projects share a name or pin", file=sys.stderr)
    if any(report[key] for key in ("added", "changed", "older", "not_in_export")):
        details = output.with_name(output.stem + ".changes.json")
        details.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"  details in {details}", file=sys.stderr)


def convert(tables: dict, *, geofence_m: float, max_geofence_m: float, source_url: str,
            retrieved: date | None, wrong_pins: set[str] = frozenset(), known: list[dict] = ()):
    """Seed projects, a Counter of skip reasons and a Counter of location notes.

    `known` holds projects from elsewhere. Those that the export lacks count as neighbours of its pins.
    """
    contracts = {clean(r.get("Contract ID")): r for r in tables["contracts"]}
    offices = {clean(r.get("Contract ID")): clean(r.get("Implementing Office")) for r in tables["contracts"]}
    points, agencies, bad_points = defaultdict(list), defaultdict(set), Counter()
    contract_ids, places, unplaced = defaultdict(set), defaultdict(lambda: defaultdict(set)), Counter()
    for row in tables["components"]:
        project_id = clean(row.get("Project ID"))
        source_contract_id = clean(row.get("Contract ID"))
        if source_contract_id:
            contract_ids[project_id].add(source_contract_id)
        office = offices.get(source_contract_id)
        if office:
            agencies[project_id].add(office)
        for column in ("Region", "Province", "Legislative District", "Municipality/City", "Infra Type"):
            if value := clean(row.get(column)):
                places[project_id][column].add(value)
        lat, lon = parse_float(row.get("Start Latitude")), parse_float(row.get("Start Longitude"))
        if lat is None or lon is None:
            unplaced[project_id] += 1
            continue
        if not in_philippines(lat, lon):
            if not in_philippines(lon, lat):
                bad_points[project_id] += 1
                continue
            lat, lon = lon, lat  # columns swapped; the Philippine ranges do not overlap
        points[project_id].append((lat, lon))

    codes = {clean(r.get("Project Code")).upper() for r in tables["main"]}
    if both := sorted({c for ids in contract_ids.values() for c in ids if c.upper() in codes}):
        raise ExportError(f"Used as both a project code and a contract ID: {', '.join(both[:5])}")

    centres = {code: (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
               for code, pts in points.items()}
    others = {p["contract_id"]: p for p in known if p["contract_id"].upper() not in codes
              and p["latitude"] is not None and p["location_note"] != "from_title"}
    in_crowd = crowded(
        centres | {code: (p["latitude"], p["longitude"]) for code, p in others.items()},
        contract_ids | {code: {p["source_contract_id"]} - {None} for code, p in others.items()},
    )

    projects, skipped, notes, seen = [], Counter(), Counter(), set()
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
        centre, reach, note = (None, None), 0.0, None
        written = title_point(name)
        if not pts:
            note = "outside_country" if bad_points[contract_id] else "no_coordinates"
            if written and contract_id not in wrong_pins:
                centre, note = written, "from_title"
        else:
            centre = centres[contract_id]
            gap = distance_m(centre, written) if written else None
            reach = max(distance_m(centre, p) for p in pts)
            if contract_id in wrong_pins or (gap > MAX_TITLE_GAP_M if written else contract_id in in_crowd):
                centre, reach, note = (None, None), 0.0, "doubtful"
            elif reach > max_geofence_m:
                centre, reach, note = (None, None), 0.0, "spread_out"
            elif unplaced[contract_id] or bad_points[contract_id]:
                note = "partial"
        if note:
            notes[note] += 1
        # With several contracts, no single ID or cost stands for the project.
        ids, place = contract_ids[contract_id], places[contract_id]
        contract = min(ids) if len(ids) == 1 else None
        joined = {c: "; ".join(sorted(place[c])) or None for c in ("Region", "Province", "Legislative District")}
        agency = sorted(agencies[contract_id])
        projects.append({
            "contract_id": contract_id,
            "source_contract_id": contract,
            "name": name,
            "agency": "; ".join(agency) or DEFAULT_AGENCY,
            "latitude": None if centre[0] is None else round(centre[0], 7),
            "longitude": None if centre[1] is None else round(centre[1], 7),
            "location_note": note,
            "geofence_m": float(max(geofence_m, math.ceil(reach))),
            "region": joined["Region"],
            "province": joined["Province"],
            "district": joined["Legislative District"],
            "cities": sorted(place["Municipality/City"]),
            "infra_types": sorted(place["Infra Type"]),
            **contract_details(contracts.get(contract, {})),
            "source_url": source_url.format(contract_id=contract_id),
            "source_name": SOURCE_NAME,
            "source_retrieved": retrieved.isoformat() if retrieved else None,
        })
    return projects, skipped, notes


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("export", type=Path, help="DIME export ZIP, or a folder with its three CSV files")
    parser.add_argument("output", type=Path, help="seed JSON to write, e.g. data/dime_seed.json")
    parser.add_argument("--geofence-m", type=float, default=DEFAULT_GEOFENCE_M,
                        help="smallest geofence radius (default %(default)g)")
    parser.add_argument("--max-geofence-m", type=float, default=DEFAULT_MAX_GEOFENCE_M,
                        help="give no pin to projects whose components need a wider geofence (default %(default)g)")
    parser.add_argument("--source-url", default=DEFAULT_SOURCE_URL,
                        help="attribution link per project; {contract_id} is replaced (default: %(default)s)")
    parser.add_argument("--wrong-pins", type=Path, default=WRONG_PINS,
                        help="CSV of project codes whose pin people reported as wrong (default: %(default)s)")
    parser.add_argument("--retrieved", type=date.fromisoformat,
                        help="export date, YYYY-MM-DD (default: read from the export's banner line)")
    args = parser.parse_args(argv)

    if not 0 < args.geofence_m <= args.max_geofence_m:
        parser.error("need 0 < --geofence-m <= --max-geofence-m")
    if "{contract_id}" not in args.source_url:
        parser.error("--source-url must contain {contract_id}")

    try:
        tables = read_export(args.export)
        projects, skipped, notes = convert(
            tables, geofence_m=args.geofence_m, max_geofence_m=args.max_geofence_m, source_url=args.source_url,
            retrieved=args.retrieved or tables["exported"], wrong_pins=read_wrong_pins(args.wrong_pins),
        )
    except ExportError as error:
        raise SystemExit(f"{args.export}: {error}")
    if projects:
        if not (args.retrieved or tables["exported"]):
            print("No export date found; pass --retrieved YYYY-MM-DD so pages can show it.", file=sys.stderr)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        report_changes(args.output, projects)
        # Written beside the output and then renamed, so that a failure leaves the old file whole.
        partial = args.output.with_name(args.output.name + ".partial")
        partial.write_text(json.dumps(projects, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        os.replace(partial, args.output)
        print(f"Wrote {len(projects)} of {len(tables['main'])} projects to {args.output}", file=sys.stderr)
    else:
        print(f"No projects to write, so {args.output} was left as it was.", file=sys.stderr)
    for reason, count in skipped.most_common():
        print(f"  skipped {count}: {reason}", file=sys.stderr)
    for note, count in notes.most_common():
        print(f"  location note on {count}: {note}", file=sys.stderr)
    return 0 if projects else 1


if __name__ == "__main__":
    sys.exit(main())
