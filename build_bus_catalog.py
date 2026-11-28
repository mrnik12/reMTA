"""Build the offline route index and per-route stops from the six MTA bus GTFS archives."""

import argparse
from collections import Counter, defaultdict
import csv
import io
from math import asinh, pi, radians, tan
from pathlib import Path
import plistlib
import re
from struct import pack
from zipfile import ZipFile


def rows(archive, name):
    with archive.open(name + ".txt") as raw, io.TextIOWrapper(raw, encoding="utf-8-sig", newline="") as stream:
        yield from csv.DictReader(stream)

def badge_colors(route):
    def color(field, default):
        value = (route.get(field) or "").strip()
        return int(value, 16) if re.fullmatch(r"[0-9a-fA-F]{6}", value) else default

    background = color("route_color", 0x0039A6)
    # The rider-facing orange badge uses black text in the MTA app.
    foreground = 0 if background == 0xFAA61A else color("route_text_color", 0xFFFFFF)
    return {"badgeColor": background, "badgeTextColor": foreground}


def ordered_stops(patterns):
    by_popularity = sorted(patterns, key=lambda stops: (patterns[stops], len(stops), stops), reverse=True)
    ordered = list(dict.fromkeys(by_popularity[0]))
    for pattern in by_popularity[1:]:
        for index, stop in enumerate(pattern):
            if stop in ordered:
                continue
            previous = next((item for item in reversed(pattern[:index]) if item in ordered), None)
            following = next((item for item in pattern[index + 1:] if item in ordered), None)
            if following is not None:
                ordered.insert(ordered.index(following), stop)
            elif previous is not None:
                ordered.insert(ordered.index(previous) + 1, stop)
            else:
                ordered.append(stop)
    return ordered, by_popularity[0][-1]


def map_point(lat, lon):
    world = 2 ** 28
    return (round((float(lon) + 180) / 360 * world - 79000000),
            round((1 - asinh(tan(radians(float(lat)))) / pi) * world / 2 - 100900000))


def simplify(path, tolerance):
    if len(path) < 3:
        return path
    keep = {0, len(path) - 1}
    pending = [(0, len(path) - 1)]
    while pending:
        first, last = pending.pop()
        x, y = path[first]
        dx, dy = path[last][0] - x, path[last][1] - y
        length = dx * dx + dy * dy
        farthest, error = None, tolerance ** 2
        for i in range(first + 1, last):
            px, py = path[i][0] - x, path[i][1] - y
            part = max(0, min(1, (px * dx + py * dy) / length)) if length else 0
            distance = (px - part * dx) ** 2 + (py - part * dy) ** 2
            if distance > error:
                farthest, error = i, distance
        if farthest is not None:
            keep.add(farthest)
            pending.extend(((first, farthest), (farthest, last)))
    return [path[i] for i in sorted(keep)]


def write_stop_index(routes, by_route, output):
    stops = {}
    services = defaultdict(set)
    for route_index, route in enumerate(routes):
        for group_index, group in enumerate(by_route[route["id"]]):
            for stop_id, name, lat, lon in group["stops"]:
                stops[stop_id] = (*map_point(lat, lon), name)
                services[stop_id].add((route_index, group_index))

    stop_records, links, names = bytearray(), bytearray(), bytearray()
    name_offsets = {}
    # Sorting by northing lets the app binary-search into the visible latitude band.
    for stop_id, (x, y, name) in sorted(stops.items(), key=lambda item: (item[1][1], item[1][0], item[0])):
        if name not in name_offsets:
            name_offsets[name] = len(names)
            names.extend(name.encode("utf-8") + b"\0")
        stop_links = sorted(services[stop_id])
        stop_records.extend(pack("<iiIIHH", x, y, int(stop_id), name_offsets[name], len(links) // 4, len(stop_links)))
        for route_index, group_index in stop_links:
            links.extend(pack("<HBB", route_index, group_index, 0))
    (output / "MTABusStopIndex.bin").write_bytes(pack("<2I", len(stops), len(links) // 4) + stop_records + links + names)


def build_catalog(inputs, output):
    routes, stops_by_id = {}, {}
    patterns = defaultdict(Counter)
    route_shapes = defaultdict(set)
    for area in ("bx", "b", "m", "q", "si", "busco"):
        with ZipFile(inputs / f"gtfs_{area}.zip") as archive:
            route_keys = {}
            for route in rows(archive, "routes"):
                route_id = route["route_id"]
                agency = route["agency_id"]
                key = f"{agency}_{route_id}"
                route_keys[route_id] = key
                routes[key] = {"id": key, "code": route["route_short_name"] or route_id,
                               "name": route["route_long_name"], "description": route["route_desc"],
                               **badge_colors(route)}
            for stop in rows(archive, "stops"):
                stops_by_id[stop["stop_id"]] = (stop["stop_name"].strip(), float(stop["stop_lat"]), float(stop["stop_lon"]))
            trips, shape_routes = {}, defaultdict(set)
            for trip in rows(archive, "trips"):
                route_key = route_keys[trip["route_id"]]
                trips[trip["trip_id"]] = (route_key, trip["direction_id"] or "0")
                shape_routes[trip["shape_id"]].add(route_key)
            shapes = defaultdict(list)
            for point in rows(archive, "shapes"):
                if point["shape_id"] in shape_routes:
                    shapes[point["shape_id"]].append((int(point["shape_pt_sequence"]),
                        map_point(point["shape_pt_lat"], point["shape_pt_lon"])))
            for shape, points in shapes.items():
                for route_key in shape_routes[shape]:
                    route_shapes[route_key].add(tuple(point for _, point in sorted(points)))
            trip_stops = defaultdict(list)
            for stop in rows(archive, "stop_times"):
                trip_stops[stop["trip_id"]].append((int(stop["stop_sequence"]), stop["stop_id"]))
            for trip, stops in trip_stops.items():
                patterns[trips[trip]][tuple(stop for _, stop in sorted(stops))] += 1

    by_route = defaultdict(list)
    for (route_key, direction), variants in sorted(patterns.items()):
        stops, terminal = ordered_stops(variants)
        by_route[route_key].append({"direction": direction, "terminal": stops_by_id[terminal][0],
                                    "stops": [[stop, stops_by_id[stop][0].replace("/", " / "),
                                               *stops_by_id[stop][1:]] for stop in stops]})
    active = sorted((routes[key] for key in by_route),
                    key=lambda route: [int(part) if part.isdigit() else part.casefold()
                                       for part in re.split(r"(\d+)", route["code"])])
    stop_directory = output / "BusStops"
    stop_directory.mkdir(parents=True, exist_ok=True)
    # Stagger the palette among route numbers, then pack each color into one draw range.
    for index, route in enumerate(active):
        route["mapColor"] = index % 8
        route["directions"] = [{key: group[key] for key in ("direction", "terminal")}
                               for group in by_route[route["id"]]]
    geometry = []
    overview = set()
    for index, route in enumerate(sorted(active, key=lambda route: route["mapColor"])):
        route["mapIndex"] = index
        segments = set()
        for shape in route_shapes[route["id"]]:
            points = simplify(shape, 12)
            segments.update(tuple(sorted((a, b))) for a, b in zip(points, points[1:]) if a != b)
            points = simplify(shape, 100)
            overview.update(tuple(sorted((a, b))) for a, b in zip(points, points[1:]) if a != b)
        if not segments:
            raise ValueError(f"Missing shape for {route['id']}")
        geometry.append(b"".join(pack("<4f", *a, *b) for a, b in sorted(segments)))
    (output / "MTABusGeometry.bin").write_bytes(
        pack(f"<{len(geometry)}I", *(len(data) // 16 for data in geometry)) + b"".join(geometry))
    (output / "MTABusOverview.bin").write_bytes(b"".join(pack("<4f", *a, *b) for a, b in sorted(overview)))
    for route in active:
        name = route["id"]
        if not re.fullmatch(r"[A-Za-z0-9+_ -]+", name):
            raise ValueError(f"Unexpected route ID {name!r}")
        (stop_directory / (name + ".plist")).write_bytes(plistlib.dumps(by_route[name], fmt=plistlib.FMT_BINARY))
    (output / "MTABusRoutes.plist").write_bytes(plistlib.dumps(active, fmt=plistlib.FMT_BINARY))
    write_stop_index(active, by_route, output)
    print(f"{len(active)} routes and {sum(len(groups) for groups in by_route.values())} directions")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path)
    parser.add_argument("resources", type=Path)
    args = parser.parse_args()
    build_catalog(args.archives, args.resources)
