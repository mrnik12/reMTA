"""Build the relay's stop allowlist from the iOS app's bundled catalog."""

from pathlib import Path
import json
import plistlib

directory = Path(__file__).resolve().parent
resources = directory.parent / "Resources"
routes = plistlib.loads((resources / "MTABusRoutes.plist").read_bytes())
allowlist = {}
for route in routes:
    route_id = route["id"]
    groups = plistlib.loads((resources / "BusStops" / (route_id + ".plist")).read_bytes())
    allowlist[route_id] = {group["direction"]: [stop[0] for stop in group["stops"]] for group in groups}
(directory / "route-stops.json").write_text(json.dumps(allowlist, separators=(",", ":")), encoding="utf-8")
