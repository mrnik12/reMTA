"""Build a compact MapKit transit overlay and route directory from MTA data."""

import argparse
import json
import math
import plistlib
import struct
from collections import defaultdict
from pathlib import Path
from zipfile import ZipFile

from build_catalog import csv_rows


GRID = 20000  # Roughly five metres between grid points in NYC.
SERVICES = {"ST": "GS", "SF": "FS", "SR": "H", "SIR": "SI", "5 Peak": "5"}
EXPRESS = {"6": "6X", "7": "7X", "F": "FX"}  # These variants use the same tracks.


def distance_to_segment_sq(point, first, last):
    x = (point[0] - first[0]) * 0.76
    y = point[1] - first[1]
    dx = (last[0] - first[0]) * 0.76
    dy = last[1] - first[1]
    length_sq = dx * dx + dy * dy
    along = max(0, min(1, (x * dx + y * dy) / length_sq)) if length_sq else 0
    return (x - along * dx) ** 2 + (y - along * dy) ** 2


def simplify(points, tolerance):
    if len(points) <= 2:
        return points
    keep = {0, len(points) - 1}
    pending = [(0, len(points) - 1)]
    while pending:
        start, end = pending.pop()
        farthest, distance = None, tolerance * tolerance
        for index in range(start + 1, end):
            candidate = distance_to_segment_sq(points[index], points[start], points[end])
            if candidate > distance:
                farthest, distance = index, candidate
        if farthest is not None:
            keep.add(farthest)
            pending.extend(((start, farthest), (farthest, end)))
    return [points[index] for index in sorted(keep)]


def merge_paths(edges):
    graphs = defaultdict(lambda: defaultdict(set))
    for (first, last), mask in edges.items():
        graphs[mask][first].add(last)
        graphs[mask][last].add(first)
    for mask, graph in sorted(graphs.items()):
        visited = set()
        # Junctions first. The final pass through the vertices handles closed loops.
        starts = [point for point in graph if len(graph[point]) != 2] + list(graph)
        for start in starts:
            for neighbor in sorted(graph[start]):
                edge = tuple(sorted((start, neighbor)))
                if edge in visited:
                    continue
                visited.add(edge)
                path = [start, neighbor]
                while len(graph[path[-1]]) == 2 and path[-1] != start:
                    next_point = next(iter(graph[path[-1]] - {path[-2]}))
                    edge = tuple(sorted((path[-1], next_point)))
                    if edge in visited:
                        break
                    visited.add(edge)
                    path.append(next_point)
                yield mask, path


def pack(paths, tolerance):
    # Merge pieces that simplify to the same geometry, including reversed paths.
    simplified = {}
    for mask, path in paths:
        points = simplify(path, tolerance)
        for first, last in zip(points, points[1:]):
            if first != last:
                key = tuple(sorted((first, last)))
                start, end, routes = simplified.get(key, (first, last, 0))
                simplified[key] = start, end, routes | mask
    return b"".join(
        struct.pack("<iiiiI", *first, *last, mask)
        for _, (first, last, mask) in sorted(simplified.items())
    )


def align_brighton_corridor(paths):
    # MTA publishes separate express/local centerlines for B and Q in Brooklyn.
    # Use Q's centerline for the shared Brighton Beach to DeKalb corridor.
    def distance(first, last):
        return distance_to_segment_sq(first, last, last)

    b_index, b = min(enumerate(paths["B"]), key=lambda item: min(p[1] for p in item[1]))
    ends = b[0], b[-1]
    q = min(paths["Q"], key=lambda path: max(min(distance(end, p) for p in path) for end in ends))
    start, finish = [min(range(len(q)), key=lambda index: distance(end, q[index])) for end in ends]
    if abs(start - finish) < 30 or max(distance(b[0], q[start]), distance(b[-1], q[finish])) > 36:
        raise ValueError("Cannot identify the shared B/Q Brighton corridor")
    corridor = q[min(start, finish):max(start, finish) + 1]
    if start > finish:
        corridor = corridor[::-1]
    if max(min(distance(p, other) for other in corridor) for p in b[::10]) > 100:
        raise ValueError("The B and Q alignments no longer track the same corridor")
    paths["B"][b_index] = [b[0], *corridor, b[-1]]


MATCH_STEP = 4.0  # Roughly 22 m, dense enough to align adjacent express/local centerlines.
MATCH_DISTANCE = 5.0
MIN_SHARED_STEPS = 8
MIN_SHARED_LENGTH = 22.0  # Roughly 120 m; brief crossings stay separate.


def metric_delta(first, last):
    return ((last[0] - first[0]) * 0.76, last[1] - first[1])


def sample_path(path):
    # Keep original vertices, but subdivide long steps for nearest-point matching.
    samples = [path[0]]
    for first, last in zip(path, path[1:]):
        steps = max(1, math.ceil(math.hypot(*metric_delta(first, last)) / MATCH_STEP))
        for index in range(1, steps + 1):
            point = tuple(round(a + (b - a) * index / steps) for a, b in zip(first, last))
            if point != samples[-1]:
                samples.append(point)
    return samples


def tangents(path):
    # Look past small digitization zigzags when comparing the two paths.
    return [metric_delta(path[max(0, i - 2)], path[min(len(path) - 1, i + 2)])
            for i in range(len(path))]


def align_shared_corridors(source_paths, route_stations, station_points):
    index = defaultdict(list)
    references = []
    result = defaultdict(list)
    for route in sorted(source_paths):
        anchors = {}
        for other in result:
            common = route_stations[route] & route_stations[other]
            if len(common) >= 2:
                anchors[other] = [station_points[station] for station in sorted(common) if station in station_points]
        for source in source_paths[route]:
            if len(source) < 2:
                continue
            path = sample_path(source)
            matches = []
            last = None
            for point, tangent in zip(path, tangents(path)):
                x, y = point[0] // 8, point[1] // 8
                nearest = None
                score = float("inf")
                for cell_x in range(x - 1, x + 2):
                    for cell_y in range(y - 1, y + 2):
                        for ref_id, position, candidate, direction, owner in index.get((cell_x, cell_y), ()):
                            if owner not in anchors:
                                continue
                            distance = math.hypot(*metric_delta(point, candidate))
                            if distance > MATCH_DISTANCE:
                                continue
                            dot = tangent[0] * direction[0] + tangent[1] * direction[1]
                            length = math.hypot(*tangent) * math.hypot(*direction)
                            if length == 0 or abs(dot) < 0.88 * length:
                                continue
                            sign = 1 if dot > 0 else -1
                            same = (last is not None and last[0] == ref_id and last[2] == sign and
                                    -1 <= (position - last[1]) * sign <= 6)
                            cost = distance - (1.5 if same else 0)
                            if cost < score:
                                nearest, score = (ref_id, position, sign, owner), cost
                matches.append(nearest)
                last = nearest

            aligned = []
            start = 0
            while start < len(path):
                first = matches[start]
                end = start + 1
                if first:
                    ref_id, initial, sign, owner = first
                    previous = initial
                    while end < len(path) and matches[end]:
                        ref, position, direction, _ = matches[end]
                        if ref != ref_id or direction != sign or not -1 <= (position - previous) * sign <= 6:
                            break
                        previous = position
                        end += 1
                    ref_path = references[ref_id]
                    advance = (previous - initial) * sign
                    if end - start >= MIN_SHARED_STEPS and advance >= MIN_SHARED_STEPS - 2:
                        overlap = ref_path[min(initial, previous):max(initial, previous) + 1]
                        if sign < 0:
                            overlap = overlap[::-1]
                        # Require a nearby station served by both routes to avoid
                        # merging independent neighboring lines or grade crossings.
                        xs, ys = zip(*overlap)
                        xmin, xmax, ymin, ymax = min(xs), max(xs), min(ys), max(ys)
                        nearby = [p for p in anchors[owner] if xmin - 75 <= p[0] <= xmax + 75
                                  and ymin - 75 <= p[1] <= ymax + 75]
                        length = sum(math.hypot(*metric_delta(a, b)) for a, b in zip(overlap, overlap[1:]))
                        if length >= MIN_SHARED_LENGTH and any(
                            math.hypot(*metric_delta(p, sample)) <= 65
                            for p in nearby for sample in overlap[::4]
                        ):
                            aligned.extend(overlap)
                            start = end
                            continue
                aligned.extend(path[start:end])
                start = end

            # The endpoints keep branch connections and published termini intact.
            canonical = [path[0]]
            for point in (*aligned, path[-1]):
                if point != canonical[-1]:
                    canonical.append(point)
            result[route].append(canonical)

        # Only publish finished reference paths. Later services can reuse the
        # exact same vertices and route masks then combine in the existing packer.
        for path in result[route]:
            ref_id = len(references)
            references.append(path)
            for pos, (point, tangent) in enumerate(zip(path, tangents(path))):
                index[point[0] // 8, point[1] // 8].append((ref_id, pos, point, tangent, route))
    return result


def build(static_zip, service_geojson, resources):
    with (resources / "MTASubwayCatalog.plist").open("rb") as file:
        catalog = plistlib.load(file)
    complex_for_stop = catalog["complexForStop"]
    with ZipFile(static_zip) as archive:
        routes = sorted(csv_rows(archive, "routes"), key=lambda row: row["route_id"])
        trip_routes = {row["trip_id"]: row["route_id"] for row in csv_rows(archive, "trips")}
        route_stations = defaultdict(set)
        for row in csv_rows(archive, "stop_times"):
            complex_id = complex_for_stop.get(row["stop_id"])
            if complex_id:
                route_stations[trip_routes[row["trip_id"]]].add(complex_id)

    assert len(routes) <= 32
    route_bits = {route["route_id"]: 1 << index for index, route in enumerate(routes)}
    metadata = [
        {"id": route["route_id"], "bullet": route["route_short_name"], "name": route["route_long_name"],
         "color": route["route_color"], "mask": route_bits[route["route_id"]],
         "stations": sorted(route_stations[route["route_id"]])}
        for route in routes
    ]
    source_paths = defaultdict(list)
    for feature in json.loads(service_geojson.read_bytes())["features"]:
        service = feature["properties"]["service"]
        route = SERVICES.get(service, service)
        geometry = feature["geometry"]
        paths = geometry["coordinates"] if geometry["type"] == "MultiLineString" else [geometry["coordinates"]]
        source_paths[route].extend([tuple(round(axis * GRID) for axis in point[:2]) for point in path]
                                   for path in paths)
    align_brighton_corridor(source_paths)
    station_points = {station["id"]: (round(station["longitude"] * GRID), round(station["latitude"] * GRID))
                      for station in catalog["stations"]}
    shared_paths = align_shared_corridors(source_paths, route_stations, station_points)
    edges = defaultdict(int)
    for route, paths in shared_paths.items():
        mask = route_bits[route] | route_bits.get(EXPRESS.get(route), 0)
        for points in paths:
            for first, last in zip(points, points[1:]):
                if first != last:
                    edges[tuple(sorted((first, last)))] |= mask
    assert set(route_stations) == set(route_bits)
    paths = list(merge_paths(edges))
    detailed = pack(paths, 2.0)
    overview = pack(paths, 7.0)
    for level in (detailed, overview):
        covered = 0
        for *_, mask in struct.iter_unpack("<iiiiI", level):
            covered |= mask
        assert covered == (1 << len(routes)) - 1
    with (resources / "MTATransitMap.plist").open("wb") as file:
        plistlib.dump({"lines": metadata, "detail": detailed, "overview": overview}, file, fmt=plistlib.FMT_BINARY)
    print(f"{len(routes)} services, {len(overview) // 20} overview segments, {len(detailed) // 20} detailed segments")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("static_zip", type=Path)
    parser.add_argument("service_geojson", type=Path)
    parser.add_argument("resources", type=Path)
    arguments = parser.parse_args()
    build(arguments.static_zip, arguments.service_geojson, arguments.resources)
