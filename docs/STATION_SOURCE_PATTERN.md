# Shared design: catalogue-only HTML station sources

Status: awaiting approval. Branch `station-source-pattern`.

## Decisions taken

| Topic | Decision |
|---|---|
| Catalogue loading | Bundle + ETag refresh; other WU countries download on demand |
| Tap popup | In-app webview sheet, external-browser fallback on desktop |
| Parsing | Separate fetch by the reader |
| Reading policy | On tap only, both sources |

## The shape being generalised

Weather Underground and Holfuy both have:

- **a catalogue of nearby stations**, built by the federation pipeline;
- **no discovery or lookup API** the app may call;
- **no app-side key**;
- **a per-station page** that renders the current reading as HTML.

Today the two providers are built differently:

| | Holfuy | WU PWS |
|---|---|---|
| Catalogue | Downloaded with ETag, bundled asset fallback | Per-country JSON, on-demand download |
| Icons | Immediately from the catalogue | Immediately from the catalogue |
| Readings | On tap only, serialized, cached | Auto-read for every station in view |
| Popup | A details dialog, no station page | Same dialog |
| Result type | `HolfuyReading` (ok / offline / unavailable) | bare `WindData?` |

## The shared pattern

### 1. `StationCatalogueService`

One config per source:

```dart
class StationCatalogueConfig {
  final String? assetPath;       // bundled fallback, null for on-demand
  final String manifestUrl;      // or a single file URL
  final String cacheFileName;
  final Duration checkInterval;  // when to ask the master
  final Duration maxAge;         // last-resort freshness
}
```

Responsibilities:

- `load()` returns the local copy with no network;
- `ensureFresh()` runs at startup, off the map path: `If-None-Match` with the
  stored ETag, a download only on a change;
- writes atomically under the app support directory;
- the bundled asset is the fallback for every failure;
- per-country WU files without an asset download on first use and are then
  cached, so a second view is local.

Persistence model: the bundled file is the seed; the downloaded copy on disk
wins; the ETag/Last-Modified validators live in `SharedPreferences`. A weekly
check is enough for files that change only when a human merges the pipeline's
PR.

### 2. `StationPageReader`

One config per source:

```dart
class StationPageConfig {
  final String Function(String id) pageUrl;   // what the popup shows
  final String Function(String id) parseUrl;  // what the parser fetches
  final StationReading Function(String html) parse;
}
```

Responsibilities:

- `requestReading(id)`: single-flight per station, serialized across
  stations, at least a per-source interval apart, cached for a TTL;
- `StationReading` result: `ok(wind)` / `offline(reason, lastUpdate)` /
  `unavailable()`, so the dialog can say *why* there is no wind;
- `pageUrl` for the popup.

### 3. `CatalogueStationProvider` base class

Implements `WeatherStationProvider`:

- `fetchStations(bounds)`: catalogue rows in bounds, cached readings attached.
  No network, so icons appear at once;
- `fetchWeatherData(stations)`: cached readings only, never a fan-out;
- `requestReading(id)`: delegates to `StationPageReader`;
- `warmCache()`: `catalogue.ensureFresh()`;
- `pushesProgressively`: false. There is no background pass.

The marker dialog asks any `OnDemandStationReader` for a reading when the
station has none, and updates the marker when the parse returns. That is the
progressive behaviour: icon first, barb on the tap.

## Tap flow

1. Tap a station marker.
2. The dialog opens immediately with the station identity.
3. The reader fetches the parse URL and parses the reading.
4. The barb and the reading appear; the marker behind updates.
5. "View More..." opens the station page in an in-app sheet on Android
   (`flutter_inappwebview`), and in the external browser on desktop.

Every provider supplies that page or a provider page. On-demand sources use
`OnDemandStationReader.stationPageUrl`. The other sources use
`WeatherStation.dataUrl`. AWC uses its decoded METAR page. NWS uses weather.gov.
BOM uses the station's six-digit BOM station number in the accessible-observations
URL.

The parse and the popup use the same URL for WU (the dashboard page). Holfuy
uses its widget URL to parse and its monitor page to display.

## Migration plan

1. **Models.** Generalise `HolfuyReading` into `StationReading`; add the two
   config classes.
2. **Catalogue service.** Extract `HolfuyStationsDownloadService` into
   `StationCatalogueService` + a Holfuy config; keep the bundled asset and
   ETag behaviour.
3. **WU catalogue.** Bundle `assets/data/pws/au.json` (571 KB) and a manifest;
   other countries use the existing download path. The shared service gets a
   per-country config factory.
4. **Page reader.** Extract Holfuy's `requestReading` into `StationPageReader`
   with its parser; add WU's page parser as a second config.
5. **Base class.** Add `CatalogueStationProvider`; move Holfuy onto it.
6. **Move WU.** Catalogue + tap-only reader; delete its automatic reading pass
   and the in-view batching. It keeps `PwsPageReader` only as the parser behind
   `StationPageReader`.
7. **UI.** The dialog reads through the shared interface for both sources. WU
   markers use the Holfuy icon on the map.
8. **Popup.** Add the webview sheet with the browser fallback.
9. **Tests.** Fake catalogue and fake page fetch: single-flight, pacing,
   offline, ETag 304, on-demand download, bundled fallback.

## Risks

- The WU AU file is 571 KB of APK. Bundle only the home country and download
  the rest.
- Holfuy's parse URL is a widget endpoint; its display URL is a different page.
- HTML markup changes break a parser. Every parser fails closed and logs.
- Moving WU to tap-only removes the at-a-glance barbs. That is the brief.

## Approval

Approve this design before implementation starts.
