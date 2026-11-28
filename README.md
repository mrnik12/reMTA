# reMTA 0.7.6

Unofficial NYC subway and bus app for jailbroken ARMv7 iPhones targeting iOS 6.0. Earlier builds were tested on an iPhone 4S. iPhone 3GS and iOS 6.0–6.1.2 still need device testing.

This is a public beta. Plan Trip and More are unfinished. When reporting a bug, include your device model, iOS version, and steps to reproduce it.

On launch, allow Location Services to center Subway near you within the New York subway area. With location unavailable or outside coverage, Subway opens in Midtown. Tap the location arrow at the lower left of the map to recenter after panning. Each request stops after a usable fix or a timeout.

Subway opens on an offline map with colored MTA routes, a simple shoreline and muted land and water. Live train arrivals require an internet connection. Faint street outlines appear as you zoom in, followed by outlines of larger buildings. At neighborhood zoom, station names and route bullets appear when there is room beside the dots. Tap a dot to open the native iOS 6 map callout. The callout uses the system UIKit class that MapKit used on iOS 6. If the class is missing, a tap opens station details directly. The panel shows up to five nearby stations and refreshes after the map stops moving, and the search button finds stations by name across New York City.

Drag the handle on the Subway Stations toolbar to move between the header-only, two-row, three-row, and full-height positions. Full View covers the map while keeping the navigation and tab bars available. The toolbar button cycles through these positions by tap.

Tap Lines to browse route names, colors, and stations. Open a line and tap Map to focus on it. Show All Lines on Map restores the network overview. Shared corridors draw distinct route colors side by side, with tighter spacing in wide views. The route layer uses the [MTA Subway Service Lines dataset](https://catalog.data.gov/dataset/mta-subway-service-lines) and the route names and colors in static GTFS.

Tap a station row, or tap its map dot and then the blue disclosure button, to open live arrivals. Tap a train's route bullet or row to see its reported position, stop times, and subway connections. Observed stops and past estimates are labeled separately. Stops without a published or observed time show Time unavailable. Both detail screens refresh every 30 seconds and support pull to refresh. Station countdowns tick locally from the feed's estimated stop time.

The station catalog includes the 445 station complexes in the [MTA station-complex dataset](https://data.ny.gov/d/5f5g-n3cz), including Staten Island Railway. The app reads the [MTA realtime feeds](https://api.mta.info/) and uses the [static Subway GTFS stops, paths and transfers](https://rrgtfsfeeds.s3.amazonaws.com/gtfs_subway.zip). The route bullets came from the [MTA website stylesheet](https://www.mta.info/themes/custom/bootstrap_mta/dist/mta-style.css).

In station details, tap any route bullet to read that line's MTA advisories. Active reroutes and other boarding changes appear first. The alert text uses inline route bullets and shows the posting time in Eastern Time and the planned-work window when available.

Status opens on Subway with live advisory counts for every route. Tap a route for posted and updated times, reroutes, and planned work. Tap Favorite or Unfavorite on a Status alert screen, or open Subway > Lines and use Add to Favorites or Remove from Favorites on a line. Both screens use the same saved list. The Bus segment lists MTA bus route advisories. Saved bus routes also appear in Favorites.

Bus opens on the offline bus network map. Nearby Arrivals uses the same four drawer positions as Subway, including Full View. It shows up to two live buses per row in the two-row position and up to three in the larger positions. The route badges use official MTA colors from the bundled bus GTFS schedule. Tap a row for arrivals or tap the location arrow to see arrivals near your location. Saved routes are preferred among the nearby results. Use the star in route and stop lists or Favorite on an arrivals screen to save a route to Status > Favorites. Pinch in to see route colors and nearby stops. Tap a stop marker and its disclosure button for live arrivals, then pick a route and direction if the stop serves multiple services. Tap a line to focus on a route, or use the lower-left arrow to recenter on your location. Routes also lets you search by route number or name. The route screen shows one direction at a time and lets you search stops by street or stop ID. Live arrivals use the shared Bus Time relay and need no API key from riders. The map and stop lists use the bundled [MTA bus GTFS schedules](https://www.mta.info/developers).

## Install

Install reMTA from the [Cydia source](https://mrnik12.github.io/repo/) or download the DEB or IPA from [GitHub Releases](https://github.com/mrnik12/reMTA/releases).

For a release that shares one Bus Time key across all installs, see [deploying the bus arrivals relay](bus-relay/README.md).

## Build

The verified environment is Ubuntu 24.04 on WSL 1 with GNU Make, Python 3 and the existing Theos installation at `/opt/theos`, including its ARMv7 toolchain and `iPhoneOS6.1.sdk`.

```sh
make package FINALPACKAGE=1
make ipa FINALPACKAGE=1
```

Run the commands from this directory on a Linux filesystem. On WSL, clone under `~/` so the DEB staging directory has Linux permissions. Set `THEOS=/path/to/theos` on the command line if your installation lives elsewhere. The DEB is written to `packages/` and the ad hoc-signed IPA to `reMTA.ipa`. The builds use the iOS 6.1 SDK and deploy to iOS 6.0.

To refresh the bundled indexes, pass the static GTFS ZIP and the station-complex JSON export to `python3 build_catalog.py gtfs_subway.zip station-complexes.json Resources`.
Then run `python3 build_transit_map.py gtfs_subway.zip service-lines.geojson Resources` with the service-line GeoJSON export.

To regenerate the shoreline, pass the shoreline-clipped [NYC borough GeoJSON](https://data.nyc.gov/City-Government/Borough-Boundaries/gthc-hcne) and the [U.S. Census cartographic county ZIP at 1:500,000 scale](https://www.census.gov/geographies/mapping-files/time-series/geo/cartographic-boundary.html) to `python3 build_shoreline.py boroughs.geojson counties.zip Resources/TransitShoreline.plist`.

Street and building outlines are from NYC Open Data. Run `python3 build_street_context.py roads.json buildings.json Resources/TransitStreetContext.plist` with geometry-only JSON from [NYC Street Centerline](https://data.cityofnewyork.us/d/inkn-q76z) (filter `rw_type = 1`) and [NYC Building Footprints](https://data.cityofnewyork.us/d/5zhs-2jue) (filter `shape_area >= 1200`).

If the shoreline changes, regenerate its GPU mesh with `python3 build_shoreline_mesh.py Resources/TransitShoreline.plist Resources/TransitShorelineMesh.bin`. The generator uses NumPy, Shapely and mapbox-earcut at build time.

The bundle includes `Default@2x.png` and `Default-568h@2x.png` for the original Retina and taller iPhone 5 displays. [Apple’s legacy launch image reference](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/iPhoneOSKeys.html#//apple_ref/doc/uid/TP40009252-SW25)

## License

reMTA’s original code is available under the [MIT License](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for data sources, artwork, and build tools.
