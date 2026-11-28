"""Pack NYC Open Data street and footprint geometry into offline MapKit cells."""
import argparse
from collections import defaultdict
import json
import math
import plistlib
import struct

WORLD = 1 << 28
CELL = 1 << 14


def project(point):
    lon, lat = point[:2]
    return (round((lon + 180) / 360 * WORLD),
            round((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * WORLD))


def paths(geometry):
    coordinates = geometry['coordinates']
    if geometry['type'] == 'MultiLineString':
        yield from coordinates
    elif geometry['type'] == 'MultiPolygon':
        for polygon in coordinates:
            yield from polygon
    elif geometry['type'] in ('LineString', 'Polygon'):
        yield from coordinates if geometry['type'] == 'Polygon' else [coordinates]


def pack(rows):
    cells = defaultdict(bytearray)
    for row in rows:
        for path in paths(row['the_geom']):
            points = []
            for point in map(project, path):
                if not points or point != points[-1]:
                    points.append(point)
            if len(points) < 2:
                continue
            xs, ys = zip(*points)
            data = struct.pack('<I', len(points)) + b''.join(struct.pack('<ii', *p) for p in points)
            for x in range(min(xs) // CELL, max(xs) // CELL + 1):
                for y in range(min(ys) // CELL, max(ys) // CELL + 1):
                    cells[f'{x}:{y}'].extend(data)
    return {key: bytes(blob) for key, blob in cells.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('roads')
    parser.add_argument('buildings')
    parser.add_argument('output')
    args = parser.parse_args()
    layers = {}
    for name, file in [('roads', args.roads), ('buildings', args.buildings)]:
        with open(file, encoding='utf-8') as stream:
            layers[name] = pack(json.load(stream))
    with open(args.output, 'wb') as stream:
        plistlib.dump(layers, stream, fmt=plistlib.FMT_BINARY)


if __name__ == '__main__':
    main()
