# PWS catalogue: key discovery and per-country batch build

Status: implemented on branch `pws-catalogue` in
`../paragliding_site_federation`: `src/wu_key.py`, `src/pws.py`
(`build_catalogue`), `scripts/pws_catalogue.py`, and `docs/PWS_CATALOGUE.md`
there. This file is the app-repo copy of the design.

**Implementation target: `../paragliding_site_federation`.**

## Goal

Build a catalogue of Weather Underground PWS stations around every launch in a
country. Do it as a batch job that can run on demand:

1. discover the current API key,
2. call the WU discovery API for each site in the country,
3. save the stations and their status as a per-country catalogue.

## What exists today

`paragliding_site_federation` already has the discovery core:

- `src/pws.py` — `Cache`, `Station`, `probe()`, `throttle()`, `enrich()`,
  `match_row()`, `run()`. It stores every station a probe returns in
  `state/pws_station_cache.json`, checkpoints after each probe, and matches
  offline.
- `scripts/wu_pws_stations.py` — the batch CLI. It needs
  `WUNDERGROUND_API_KEY`, or `--cache-only`.
- `app/sites.csv` — the launch catalogue: 18,761 rows, 136 countries, `au` 610.
- `app/site_weather_stations.csv` — the published nearest-station file.

The design extends these. It does not rewrite them.

## Flow

```
country code
  -> load sites for that country
  -> discover key (env -> cache -> wundermap page)
  -> per site: probe v3/location/near if not cache-covered
  -> cache checkpoints after every probe
  -> filter stations to 5 km
  -> write app/pws/<cc>.json + manifest
```

## 1. Key discovery

New module `src/wu_key.py`.

- Source: `https://www.wunderground.com/wundermap?weather-stations=temperature-wind`.
- Parse the page config for `"API_KEY":"<32 hex chars>"`. Verified live on
  2026-12-09: the key returned HTTP 200 from `location/near`.
- Validate with one `location/near` call at a fixed reference point.
- Precedence:
  1. `WUNDERGROUND_API_KEY` from the environment (a real user key),
  2. a cached key under 24 hours old,
  3. scrape the page.
- On 401 or 403: discard the key, scrape once more, retry once. Then fail.
- Never log the key. Log `key_source` and the last four characters only.
- Cache file: `state/wu_api_key.json`. **Add it to `.gitignore`.** It is a
  secret and `state/` is committed.

The key is the website's shared key, not ours. It can rotate without notice.
The run must fail closed and must not publish a broken catalogue.

## 2. Per-country batch

New CLI `scripts/pws_catalogue.py`:

```
python -m scripts.pws_catalogue --country au
python -m scripts.pws_catalogue --country au --dry-run
python -m scripts.pws_catalogue --country au --cache-only
python -m scripts.pws_catalogue --country au,de --max-probes 1000
```

- `--country` is **required**. It takes one or more explicit ISO-2 codes from
  `app/sites.csv`, for example `--country au` or `--country au,de`. There is no
  default and no `--all`: a run without `--country` exits with a usage error.
  This keeps quota spending deliberate.
- Load rows with `src.pws.load_sites()` filtered by country.
- Reuse `Cache`, `probe()`, `throttle()` and `enrich()`.
- Probe only when the cache cannot answer. Default coverage radius is 2 km.
- `--dry-run` prints probe count and time estimate. It spends nothing.
- `--max-probes` defaults to 1,200 (headroom under 1,500/day).
- A run that hits the budget checkpoints the cache and exits with a resume hint.
- A run is idempotent: same inputs, same file.

## 3. Radius and matching

- Catalogue radius: **5 km**. Store every station the probe returns within 5 km
  of the site, not only the nearest.
- Keep the existing tiers in the published CSV: on-site ≤200 m, nearby ≤2 km.
  The 5 km set is new data for the map view.
- `location/near` returns the 10 nearest. If the 10th hit is closer than 5 km,
  the answer is truncated. Record `truncated: true` for that site. Do not spend
  extra calls by default.
- Deduplicate by station id. One station links to every site within 5 km.
- Drop stations within 150 m of a closer one when both appear for one site.

## 4. Catalogue file

`app/pws/<cc>.json`:

```json
{
  "country": "au",
  "built_utc": "2026-12-09T00:00:00Z",
  "radius_m": 5000,
  "key_source": "scraped",
  "stats": {
    "sites": 610, "probed": 412, "matched": 480,
    "truncated": 3, "unmatched": 130
  },
  "stations": {
    "IBURGE35": {
      "lat": -31.853339, "lon": 116.762605,
      "qc": 1, "last_obs_epoch": 1796855658,
      "first_seen_utc": "...", "last_seen_utc": "..."
    }
  },
  "sites": {
    "ansg:123": {
      "name": "Mt Bakewell",
      "lat": -31.853, "lon": 116.765,
      "stations": [
        {"id": "IBURGE35", "distance_m": 230, "tier": "on-site"}
      ]
    }
  }
}
```

Plus `app/pws/manifest.json`: country, site count, station count, `built_utc`,
`sha256`, `key_source`.

`state/pws_station_cache.json` stays the global station store and is committed.
The per-country files are generated views of it.

## 5. Status

The discovery response carries `qcStatus` (`1` passes, `-1` none) and
`updateTimeUtc`. Store both. A station is **alive** when its last observation is
under 24 hours old. Keep dead stations in the catalogue and flag them, because a
dead station is still a finding.

The catalogue records status at build time. The app re-checks freshness when it
shows a reading.

## 6. Rate limits, quota and resume

- 3.5 seconds between probes (about 17/minute, under the 30/minute limit).
- Track calls per UTC day in `state/wu_probe_budget.json`.
- On 429: back off 60 s, then 120 s, then fail loudly.
- Checkpoint the cache after every probe, so an interrupted run resumes where
  it stopped.
- Never probe the same area twice. The cache is the record.

## 7. Failure handling

| Failure | Behaviour |
|---|---|
| Page fetch fails or key missing | Fail before any probe. Publish nothing. |
| 401/403 | Discard key, rediscover once, then fail. |
| 429 | Back off, then fail with the resume state. |
| No stations at a point | Record an empty probe. It is an answer. |
| Truncated answer | Flag the site, keep the 10 stations. |
| Partial run | Cache and catalogue stats show the shortfall. |

## 8. Tests

- Key regex against a saved wundermap fixture.
- Precedence: env beats cache, cache beats scrape.
- 401 triggers one rediscovery, then stops.
- Budget stop leaves a resumable cache.
- 5 km filter, dedupe and truncation flag.
- Idempotent output: two runs, identical files.
- All tests use a fake transport. No network.

## 9. Phases

1. `src/wu_key.py` and tests. Wire it into `wu_pws_stations.py` so the env key
   becomes one source, not the only one.
2. `scripts/pws_catalogue.py` with `--country`, `--dry-run`, `--max-probes`.
   Write `app/pws/<cc>.json` and the manifest.
3. Live run for `au` (610 sites, about 36 minutes at 3.5 s per probe).
   Review coverage.
4. Publish and document the file for the app.
5. Run further countries on demand. Add a schedule only after the on-demand
   path is proven.

## 10. Risks

- **The key is unofficial.** It can rotate or be revoked, and its use is not
  granted to us. The run must fail closed and must never publish a broken file.
- **Quota is shared** with the app's live map layer. Keep the daily budget
  below 1,500 and the pace under 30/minute.
- **Density truncation.** Ten nearest is not always five kilometres of coverage.
  Flag it rather than promise full coverage.
- **Coordinates drift.** Re-read stations on each run. A station that is absent
  for 90 days leaves the file.
- **Licensing.** Attribute Weather Underground. Store identity, position and
  status. Do not redistribute observation history.

## Open questions

1. Is `app/pws/` the right published path, next to `app/sites.csv`?
2. Do we keep the 2 km CSV tiers unchanged, and treat 5 km as map-only data?
3. Should the key cache live in `state/`, or in the runner's home directory to
   keep a secret out of the repo tree entirely?
