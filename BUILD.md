# Build reMTA

The verified environment is Ubuntu 24.04 on WSL 1 with GNU Make, Python 3 and the existing Theos installation at `/opt/theos`, including its ARMv7 toolchain and `iPhoneOS6.1.sdk`.

```sh
make package FINALPACKAGE=1
make ipa FINALPACKAGE=1
```

Run the commands from this directory on a Linux filesystem. On WSL, clone under `~/` so the DEB staging directory has Linux permissions. Set `THEOS=/path/to/theos` on the command line if your installation lives elsewhere. The DEB is written to `packages/` and the ad hoc-signed IPA to `reMTA.ipa`. The builds use the iOS 6.1 SDK and deploy to iOS 5.1. This is the first version with the backup-exclusion API used by offline PDFs and the optional locally stored Bus Time key.

To refresh the bundled indexes, pass the static GTFS ZIP and the station-complex JSON export to `python3 build_catalog.py gtfs_subway.zip station-complexes.json Resources`.
Then run `python3 build_transit_map.py gtfs_subway.zip service-lines.geojson Resources` with the service-line GeoJSON export.

To regenerate the shoreline, pass the shoreline-clipped [NYC borough GeoJSON](https://data.nyc.gov/City-Government/Borough-Boundaries/gthc-hcne) and the [U.S. Census cartographic county ZIP at 1:500,000 scale](https://www.census.gov/geographies/mapping-files/time-series/geo/cartographic-boundary.html) to `python3 build_shoreline.py boroughs.geojson counties.zip Resources/TransitShoreline.plist`.

Street and building outlines are from NYC Open Data. Run `python3 build_street_context.py roads.json buildings.json Resources/TransitStreetContext.plist` with geometry-only JSON from [NYC Street Centerline](https://data.cityofnewyork.us/d/inkn-q76z) (filter `rw_type = 1`) and [NYC Building Footprints](https://data.cityofnewyork.us/d/5zhs-2jue) (filter `shape_area >= 1200`).

If the shoreline changes, regenerate its GPU mesh with `python3 build_shoreline_mesh.py Resources/TransitShoreline.plist Resources/TransitShorelineMesh.bin`. The generator uses NumPy, Shapely and mapbox-earcut at build time.

The bundle includes `Default@2x.png` and `Default-568h@2x.png` for the original Retina and taller iPhone 5 displays. [Apple’s legacy launch image reference](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/iPhoneOSKeys.html#//apple_ref/doc/uid/TP40009252-SW25)

The same bundle targets iPhone and iPad. The iPhone stays portrait-only. The iPad bundle entries enable portrait and landscape and select separate 1× and 2× icons and launch images.

For the iPad 4 hardware check, install one package and cold-launch in portrait and landscape. Verify that the home-screen icon and launch image appear and the app fills the display. Rotate with a map pin selected and with the nearby drawer partially and fully expanded. Check that search stays usable with the keyboard up, that the Direction and Maps pickers appear by their buttons, and that an alert remains readable after rotation. Test live data, location, favorites and offline PDF maps on-device. Repeat an install or upgrade and a portrait navigation smoke test on iPhone.

## iOS 5 compatibility testing

The shared ARMv7 DEB supports pull-to-refresh on arrivals, journeys and alerts.
The iOS 6 screens use the system refresh control.
Both versions use the existing OpenGL map. MapKit supplies geometry and annotation
types. On iOS 5 the existing station and stop data is shown in a glossy callout with
a native detail disclosure button. iPad subway pins still support the station popover.

On an iPhone 4S running iOS 5.1.1, install the DEB and cold-launch. Check all five tabs,
map panning and zooming, the subway and bus location arrows, and both map callouts.
Open a station and a bus stop, check live arrivals and pull-to-refresh, open a train journey,
and toggle favorites. Open subway and bus alerts in Status. Download a PDF, reopen it
offline, then delete it in More > Storage and download it again. Switch tabs and
return after backgrounding the app. Repeat launch, map, refresh and rotation checks
on iOS 6 hardware, including the iPad subway popover.

The SDK and binary checks do not exercise the device's TLS and certificate trust store.
The test uses the existing HTTPS endpoints and system trust. Live requests and new
PDF downloads need a device check even if cached maps and bundled transit data work.

For live bus arrivals, see [the Bus Time relay setup](bus-relay/README.md).
