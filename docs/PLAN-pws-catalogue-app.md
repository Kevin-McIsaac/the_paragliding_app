# Plan: the app consumes the PWS catalogue

Status: awaiting approval.

## Decisions taken

| Topic | Decision |
|---|---|
| Readings | Keyless station-page scrape |
| Integration | Extend `WeatherUndergroundPwsProvider` |
| Country files | Country bboxes in the manifest |
| Gap discovery | Catalogue only, no live probing |
| First release | AU only |

## Where the data comes from

The federation repo publishes, on `main`:

```
https://raw.githubusercontent.com/Kevin-McIsaac/paragliding_site_federation/main/app/pws/manifest.json
https://raw.githubusercontent.com/Kevin-McIsaac/paragliding_site_federation/main/app/pws/<cc>.json
```

This is the same host and review model as `app/sites.csv`, which the app already
follows through `PgeSitesConfig.catalogUrl`.

Today only `au` exists. The implementation branch must merge to `main` before
the app can download it.

## Current app state

The app does **not** use the catalogue.

- `WeatherUndergroundPwsProvider` discovers stations with
  `v3/location/near` per viewport or focus point, and reads wind from
  `pws/observations/current`. Both need a key.
- The source is paused: `awaitingValidKey = true`, so `isConfigured()` is
  false and the filter checkbox is disabled.
- No catalogue download or lookup code exists.

## Proposed design

1. **`PwsCatalogueService`** (new, `lib/services/`):
   - downloads `manifest.json` on a weekly check, like
     `PgeSitesDownloadService`;
   - downloads a country file on first need and caches it on disk;
   - exposes `stationsInBounds(bounds)` and `countriesForBounds(bounds)`;
   - writes atomically and swallows download failures.

2. **`WeatherUndergroundPwsProvider` becomes catalogue-first**:
   - `fetchStations` returns catalogue stations in the viewport immediately.
     No probe call, no key, no progressive push.
   - `isConfigured` no longer depends on a key.
   - markers, dedupe, filter and attribution stay.

3. **Manifest change in the federation build**: add `bbox` per country.
   `countriesForBounds` then picks the files without guessing.

4. **Filter and attribution**: enable the WU PWS checkbox. Keep the
   Weather Underground attribution and the marker links.

## Readings: keyless station page

For a station whose reading is missing or older than the existing
`wuMeasurementsCacheTTL`:

1. request `https://www.wunderground.com/dashboard/pws/<ID>`;
2. parse `data-wind-speed`, `data-wind-gust`, `data-wind-dir`,
   `data-status`, `data-obs-time-utc` and `data-unit`;
3. map metric values to `WindData`.

Rules:

- One request at a time, about 1.5 s apart, at most 10 per pass.
- `data-status="offline"` means no wind; keep the marker, mark it no-data.
- A parse failure keeps the station and logs a structured error. It never
  publishes a wrong wind value.
- Cache readings in memory and in `SharedPreferences`, keyed by station id.
- Reference pages are saved as fixtures: one connected, one offline.

Cost: each page is about 160 KB, so a viewport of 10 stations is about 1.6 MB
once per TTL. The cache makes repeats free.

## Data flow

```
viewport -> manifest -> country bboxes -> cached country files
        -> stations in bounds -> markers
        -> reading fetch (TTL) -> wind values
```

## Phases

1. Federation: add `bbox` to the manifest and rebuild `au`.
2. `PwsCatalogueService` with download, cache and bbox lookup. Tests use fixtures.
3. `WeatherUndergroundPwsProvider` catalogue-first; enable the filter.
4. Station-page reading scraper with fixtures and failure tests.
5. Run on Linux desktop, open a site with known AU stations, check markers and wind.

## Risks

- The station page is not an API. A markup change breaks readings. The parser
  must fail closed and log.
- 160 KB per station reading is heavy for a phone on mobile data. Cap the pass
  and respect the TTL.
- The catalogue is a snapshot. Stations that die after a build stay until the
  next build.
- `truncated` sites hold only the 10 nearest stations.
- Country files are unreachable until the federation branch merges to `main`.

## Approval

Approve this plan before implementation starts.
