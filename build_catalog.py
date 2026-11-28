"""Build the on-device station and itinerary indexes from MTA open data."""

import argparse
import csv
import io
import json
import plistlib
from collections import defaultdict
from pathlib import Path
from zipfile import ZipFile


FEEDS = {
    **dict.fromkeys(("1", "2", "3", "4", "5", "6", "6X", "7", "7X", "GS"), "gtfs"),
    **dict.fromkeys(("A", "C", "E", "H"), "gtfs-ace"),
    **dict.fromkeys(("B", "D", "F", "FX", "M", "FS"), "gtfs-bdfm"),
    **dict.fromkeys(("J", "Z"), "gtfs-jz"),
    **dict.fromkeys(("N", "Q", "R", "W"), "gtfs-nqrw"),
    "G": "gtfs-g",
    "L": "gtfs-l",
    "SI": "gtfs-si",
}

BOROUGHS = {
    "M": "Manhattan", "Bx": "Bronx", "Bk": "Brooklyn", "Q": "Queens", "SI": "Staten Island",
}
DIRECTION_NAMES = (
    "Northbound", "Southbound", "Eastbound to Queens", "Westbound to Manhattan",
    "Manhattan-bound L", "Brooklyn-bound L", "42 St Shuttle", "St George-bound", "Tottenville-bound",
)


def csv_rows(archive, name):
    with io.TextIOWrapper(archive.open(name + ".txt"), encoding="utf-8-sig") as file:
        yield from csv.DictReader(file)


def write_plist(resources, name, object_to_write):
    with (resources / (name + ".plist")).open("wb") as file:
        plistlib.dump(object_to_write, file, fmt=plistlib.FMT_BINARY)


def build(static_zip, complex_json, resources):
    complexes = json.loads(complex_json.read_bytes())
    with ZipFile(static_zip) as archive:
        stops = {row["stop_id"]: row for row in csv_rows(archive, "stops")}
        trips = {row["trip_id"]: row for row in csv_rows(archive, "trips")}
        transfers = list(csv_rows(archive, "transfers"))
        trip_stops = defaultdict(list)
        for row in csv_rows(archive, "stop_times"):
            trip_stops[row["trip_id"]].append((int(row["stop_sequence"]), row["stop_id"]))

    platform_routes = defaultdict(set)
    patterns = defaultdict(set)
    for trip_id, sequence in trip_stops.items():
        trip = trips[trip_id]
        route = trip["route_id"]
        if route not in FEEDS:
            continue
        path = tuple(stop_id for _, stop_id in sorted(sequence))
        for platform in path:
            platform_routes[platform].add(route)
        patterns[route].add((trip["shape_id"], path))

    catalog = []
    complex_for_stop = {}
    platform_ids = defaultdict(list)
    for child, row in stops.items():
        if row["parent_station"]:
            platform_ids[row["parent_station"]].append(child)

    for row in sorted(complexes, key=lambda item: (item["stop_name"].casefold(), item["complex_id"])):
        key = row["complex_id"]
        parents = row["gtfs_stop_ids"].split("; ")
        name = row["stop_name"].replace("-", "–")
        borough = BOROUGHS[row["borough"]]
        displays = sorted(set(row["daytime_routes"].split()))
        feeds = set()
        groups = defaultdict(list)
        used_names = {row["stop_name"], row["display_name"], row["constituent_station_names"], borough}
        for parent in parents:
            complex_for_stop[parent] = key
            used_names.add(stops[parent]["stop_name"])
            for platform in platform_ids[parent]:
                complex_for_stop[platform] = key
                routes = platform_routes[platform]
                if not routes:
                    continue
                feeds.update(FEEDS[route] for route in routes)
                north = platform.endswith("N")
                if routes == {"GS"}:
                    if (parent, north) in (("902", True), ("901", False)):
                        continue
                    group = 6
                elif parent.startswith("7") and routes <= {"7", "7X"}:
                    group = 2 if north else 3
                elif parent.startswith("L") and routes == {"L"}:
                    group = 4 if north else 5
                elif routes == {"SI"}:
                    group = 7 if north else 8
                else:
                    group = 0 if north else 1
                groups[group].append(platform)
        active_groups = sorted(groups)
        catalog.append({
            "id": key, "name": name, "borough": borough, "search": " ".join(sorted(used_names)),
            "latitude": float(row["latitude"]), "longitude": float(row["longitude"]), "lines": displays,
            "feeds": sorted(feeds), "directions": [DIRECTION_NAMES[group] for group in active_groups],
            "platforms": {platform: index for index, group in enumerate(active_groups) for platform in groups[group]},
        })

    street_transfers = defaultdict(set)
    for row in transfers:
        origin = complex_for_stop.get(row["from_stop_id"])
        target = complex_for_stop.get(row["to_stop_id"])
        if origin and target and origin != target and row["transfer_type"] in ("0", "1", "2"):
            street_transfers[origin].add(target)
    assert {row["stop_id"] for row in stops.values() if row["location_type"] == "1"} <= set(complex_for_stop)
    assert all(row["feeds"] and row["platforms"] for row in catalog)
    write_plist(resources, "MTASubwayCatalog", {
        "stations": catalog, "complexForStop": complex_for_stop,
        "linkedComplexes": {key: sorted(links) for key, links in street_transfers.items()},
    })
    write_plist(resources, "MTAStopNames", {key: row["stop_name"] for key, row in stops.items()})
    write_plist(resources, "MTASubwayPatterns", {
        route: [{"shape": shape, "stops": list(path)} for shape, path in sorted(paths)]
        for route, paths in patterns.items()
    })
    print(f"{len(catalog)} station complexes, {len(stops)} stop IDs, {sum(map(len, patterns.values()))} trip patterns")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("static_zip", type=Path)
    parser.add_argument("complex_json", type=Path)
    parser.add_argument("resources", type=Path)
    arguments = parser.parse_args()
    build(arguments.static_zip, arguments.complex_json, arguments.resources)
