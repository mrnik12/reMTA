"""Triangulate the bundled shoreline's even-odd land fill for OpenGL ES."""
import argparse
import math
from pathlib import Path
import plistlib
import struct

import mapbox_earcut
import numpy as np
from shapely import make_valid
from shapely.geometry import Polygon

WORLD = 1 << 28
ORIGIN = (79000000, 100900000)


def project(lon, lat):
    return ((lon + 180) / 360 * WORLD - ORIGIN[0],
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * WORLD - ORIGIN[1])


def polygons(geometry):
    if geometry.is_empty:
        return
    if geometry.geom_type == 'Polygon':
        yield geometry
    elif hasattr(geometry, 'geoms'):
        for part in geometry.geoms:
            yield from polygons(part)


def build(source):
    land = Polygon()
    for group in plistlib.loads(source.read_bytes()):
        offset = 0
        while offset < len(group):
            count, = struct.unpack_from('<I', group, offset)
            end = offset + 4 + count * 8
            points = [project(lon / 1e5, lat / 1e5)
                      for lon, lat in struct.iter_unpack('<ii', group[offset + 4:end])]
            offset = end
            for polygon in polygons(make_valid(Polygon(points))):
                land = land.symmetric_difference(polygon)
    triangles = []
    for polygon in polygons(land):
        points, ends = [], []
        for ring in (polygon.exterior, *polygon.interiors):
            points.extend(ring.coords[:-1])
            ends.append(len(points))
        vertices = np.array(points, dtype=np.float64)
        indices = mapbox_earcut.triangulate_float64(vertices, np.array(ends, dtype=np.uint32))
        mesh = vertices[indices].reshape(-1, 3, 2)
        u, v = mesh[:, 1] - mesh[:, 0], mesh[:, 2] - mesh[:, 0]
        area = abs(u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0]).sum() / 2
        if not math.isclose(area, polygon.area, rel_tol=1e-8, abs_tol=0.01):
            raise ValueError('Shoreline triangulation did not preserve land area')
        triangles.append(mesh.astype('<f4').tobytes())
    return b''.join(triangles)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('shoreline', type=Path)
    parser.add_argument('mesh', type=Path)
    args = parser.parse_args()
    mesh = build(args.shoreline)
    args.mesh.write_bytes(mesh)
    print(f'{len(mesh) // 24:,} triangles')
