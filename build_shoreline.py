"""Build the offline coastline from NYC DCP GeoJSON and Census 500k counties."""
import argparse
import json
import math
import plistlib
import struct
import zipfile


def simplify(points, tolerance=0.00014):
    x, y = points[0]
    dx, dy = points[-1][0] - x, points[-1][1] - y
    length = dx*dx + dy*dy
    farthest, split = tolerance*tolerance, 0
    for index, (px, py) in enumerate(points[1:-1], 1):
        t = max(0, min(1, ((px-x)*dx + (py-y)*dy)/length)) if length else 0
        distance = (px-x-t*dx)**2 + (py-y-t*dy)**2
        if distance > farthest:
            farthest, split = distance, index
    if split:
        return simplify(points[:split+1], tolerance)[:-1] + simplify(points[split:], tolerance)
    return [points[0], points[-1]]


def nearby_counties(archive):
    nyc = {'36005', '36047', '36061', '36081', '36085'}
    with zipfile.ZipFile(archive) as source:
        stem = next(name[:-4] for name in source.namelist() if name.endswith('.shp'))
        shapes, attrs = source.read(stem+'.shp'), source.read(stem+'.dbf')
    header, row_size = struct.unpack_from('<HH', attrs, 8)
    fields, start = {}, 1
    for at in range(32, header-1, 32):
        field = attrs[at:at+11].split(b'\0')[0].decode('ascii')
        size = attrs[at+16]
        fields[field] = slice(start, start+size)
        start += size
    offset = 100
    while offset < len(shapes):
        record, words = struct.unpack_from('>II', shapes, offset)
        polygon = shapes[offset+8:offset+8+2*words]
        offset += 8+2*words
        if struct.unpack_from('<I', polygon)[0] != 5:
            continue
        attr_offset = header+(record-1)*row_size
        fips = attrs[attr_offset:attr_offset+row_size][fields['GEOID']].decode('ascii')
        west, south, east, north = struct.unpack_from('<4d', polygon, 4)
        if fips in nyc or west > -73.42 or east < -74.54 or south > 41.04 or north < 40.28:
            continue
        parts, count = struct.unpack_from('<II', polygon, 36)
        starts = struct.unpack_from(f'<{parts}I', polygon, 44) + (count,)
        coords = list(struct.iter_unpack('<2d', polygon[44+parts*4:44+parts*4+count*16]))
        yield [coords[a:b] for a, b in zip(starts, starts[1:])]


def encode(rings):
    result = bytearray()
    for ring in rings:
        if len(ring) < 4:
            continue
        ring = [tuple(point) for point in ring]
        area = abs(sum(x1*y2-x2*y1 for (x1,y1),(x2,y2) in zip(ring, ring[1:])))
        if area < 1e-7:
            continue
        ring = simplify(ring)
        if len(ring) < 4:
            continue
        result.extend(struct.pack('<I', len(ring)-1))
        for lon, lat in ring[:-1]:
            result.extend(struct.pack('<ii', round(lon*100000), round(lat*100000)))
    return bytes(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('boroughs')
    parser.add_argument('counties')
    parser.add_argument('output')
    args = parser.parse_args()
    with open(args.boroughs, encoding='utf-8') as stream:
        features = json.load(stream)['features']
    groups = [[r for p in f['geometry']['coordinates'] for r in p] for f in features]
    groups.extend(nearby_counties(args.counties))
    with open(args.output, 'wb') as stream:
        plistlib.dump([encoded for rings in groups if (encoded := encode(rings))], stream,
                      fmt=plistlib.FMT_BINARY)


if __name__ == '__main__':
    main()
