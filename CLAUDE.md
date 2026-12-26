# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

WhereHaveIBeen is a Flask-based geospatial web application that visualizes OwnTracks GPS history on an interactive Leaflet map. Users connect to their OwnTracks server, and the app displays routes, calculates distance traveled, area explored, and other analytics.

## Running Locally

```bash
# Install dependencies
pip install -r requirements.txt

# Run the application (Waitress WSGI server on port 5000)
python app.py
```

For VS Code debugging, use the preconfigured Flask debugger in `.vscode/launch.json`.

## Environment Variables

Create a `.env` file with:
- `WHIB_FLASK_SECRET_KEY` - Flask session secret key

## Architecture

**Backend (Flask - `app.py`):**
- Session-based authentication storing OwnTracks credentials
- Proxy endpoints for the recorder (`/locations`, `/usersdevices`) and for the
  user management API's per-user compute (`/me/track`, `/me/heatmap`, `/all-roads`)
  and imported history (`/imports`, `/imports/<id>`)
- Settings persistence in Flask session (`/save_settings`, `/get_settings`)

**Frontend (Vanilla JS in `static/js/`):**
- `manageData.js` - Builds the `/me/*` query from the UI, polls while the server computes (202), holds the returned stats for the Flights toggle
- `drawOnMap.js` - Leaflet rendering of the server's corridors, flight lines and heat cells
- `logIn.js` - Authentication handling
- `progressBar.js` - Progress strip and reload-chip state
- `wrapped.js` - `/wrapped` year-in-review story (cards built from `/me/wrapped` + `/wrapped/group`, polls on 202; styles in `static/css/wrapped.css`)
- `statsPanel.js` - Stats ribbon; single source of truth for stat labels and unit formatting (imperial first, metric underneath)

**Data Flow:**
```
OwnTracks Recorder → WhereHaveIBeen-API (/api/me/track, /api/me/heatmap: flight
detection, thinning, buffer, dissolve, stats; cached per user on the Mini)
                   → Flask Backend (/me/track, /me/heatmap proxy with session auth)
                   → Frontend JS → Leaflet Map
```

All geometry and stats are computed server-side in the WhereHaveIBeen-API repo
(`track.py`); the browser only renders. A cold all-time request answers `202`
with `Retry-After` while the server computes and the client polls. Turf.js is
loaded only on `/about` for its illustration.

## Key Libraries

- **Backend:** Flask, Waitress, requests, pytz
- **Frontend:** Leaflet.js, Turf.js, Leaflet Routing Machine, Bootstrap 5

## Deployment

Production is hosted on Fly.io using Docker (see `fly.toml` and `Dockerfile`).

---

## Authentication and Connection Architecture

### System Overview

```
┌─────────────────┐     ┌──────────────────┐     ┌──────────────────┐
│     Browser     │     │  Flask Backend   │     │ OwnTracks Server │
│   (Frontend)    │     │    (app.py)      │     │    (External)    │
└────────┬────────┘     └────────┬─────────┘     └────────┬─────────┘
         │                       │                        │
         │ POST /login           │                        │
         │ (username, password,  │                        │
         │  serverurl)           │                        │
         │──────────────────────>│                        │
         │                       │                        │
         │ Set encrypted session │                        │
         │ cookie (30-day)       │                        │
         │<──────────────────────│                        │
         │                       │                        │
         │ GET /usersdevices     │                        │
         │──────────────────────>│                        │
         │                       │ GET /api/0/last        │
         │                       │ (HTTPBasicAuth)        │
         │                       │───────────────────────>│
         │                       │<───────────────────────│
         │ JSON (users/devices)  │                        │
         │<──────────────────────│                        │
         │                       │                        │
         │ GET /locations        │                        │
         │──────────────────────>│                        │
         │                       │ GET /api/0/locations   │
         │                       │ (HTTPBasicAuth)        │
         │                       │───────────────────────>│
         │                       │<───────────────────────│
         │ GeoJSON response      │                        │
         │<──────────────────────│                        │
         │                       │                        │
         │ Store in IndexedDB    │                        │
         │ (browser cache)       │                        │
└─────────────────┘     └──────────────────┘     └──────────────────┘
```

### Session-Based Authentication

**Security Model:**
- Credentials stored in Flask session cookie (not in database)
- The session is **signed** (tamper-proof) with `WHIB_FLASK_SECRET_KEY`, but
  **not encrypted** — the cookie contents are base64-readable by anyone who
  holds the cookie. The username/password are therefore exposed to the client.
  The cookie is set `Secure` + `HttpOnly` + `SameSite=Lax` to limit exposure.
- Session lifetime: 30 days (`app.permanent_session_lifetime`)
- Sign-out clears entire session (`session.clear()`)

**Session Contents:**

| Key | Description | Set By |
|-----|-------------|--------|
| `username` | OwnTracks username | `/login` |
| `password` | OwnTracks password | `/login` |
| `serverurl` | OwnTracks server URL (e.g., `https://owntracks.example.com`) | `/login` |
| `circle_size` | Buffer size setting (km) | `/save_settings` |

### API Endpoints

#### Authentication

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/login` | POST | Store OwnTracks credentials in session. Form fields: `username`, `password`, `serverurl` |
| `/sign_out` | GET | Clear session, redirect to `/` |

#### OwnTracks Proxy

These endpoints require a valid session and proxy requests to the user's OwnTracks server using HTTPBasicAuth.

| Endpoint | Method | Proxies To | Description |
|----------|--------|------------|-------------|
| `/locations` | GET | `/api/0/locations` | Fetch GPS history as GeoJSON |
| `/usersdevices` | GET | `/api/0/last` | List available users/devices |

**`/locations` Query Parameters:**
- `startdate` - ISO 8601 datetime (converted to UTC internally)
- `enddate` - ISO 8601 datetime (converted to UTC internally)
- `user` - OwnTracks username filter
- `device` - OwnTracks device filter

#### Settings

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/save_settings` | POST | Save `circleSize` to session |
| `/get_settings` | GET | Retrieve saved settings |

#### TRMNL e-ink display

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/trmnl` | GET | Compact JSON of the last N days of driving for a TRMNL 800×480 e-ink screen |
| `/trmnl/preview` | GET | WYSIWYG HTML render of that screen for local browser testing |

These accept **HTTP Basic auth** (so the TRMNL server can poll them — it can't
hold a session) and fall back to the **session cookie** (so a logged-in browser
can hit `/trmnl/preview` directly). Credentials are passed straight through to
OwnTracks, scoped to that user; an unauthenticated request returns `401` with a
`WWW-Authenticate` header so browsers prompt for login. All map projection (Web
Mercator, fitted + decimated to the screen), path building, and stats are
computed server-side. `/trmnl` returns JSON consumed by `trmnl/markup.liquid`;
`/trmnl/preview` renders `templates/trmnl_preview.html`. See `trmnl/README.md`.

The basemap uses the same OpenStreetMap tiles as the main map, positioned
server-side and grayscaled in the markup for e-ink. Tiles are served through a
`/trmnl/tile/<z>/<x>/<y>.png` proxy (in the blueprint) that adds the `Referer` /
`User-Agent` OSM requires — TRMNL's renderer sends neither, so a direct OSM fetch
is blocked. The proxy validates coordinates and caches tiles in memory.

**Query Parameters:** `days` (default 30), `tz` (IANA, default
`America/Los_Angeles`), `basemap` (`osm` default, or
`none` for line-only), `w`/`h` (map area px, default 800×400 — must match the SVG
`viewBox` in the markup).

### Per-user compute proxy

| Endpoint | Proxies To | Description |
|----------|------------|-------------|
| `/me/track` | `/api/me/track` | Buffered driving corridor, flight lines and corridor, stats |
| `/me/heatmap` | `/api/me/heatmap` | Visit-frequency grid `[gx, gy, count]` |
| `/all-roads` | `/api/aggregate-roads` | Anonymised all-users shape with `area_km2` etc. |
| `/me/roads-share` | `/api/me/roads-share` | `exclusive_share`: fraction of that shape only this account has driven (shared roads count for nobody) |

Forwarded query parameters: `from`, `to` (ISO 8601 UTC), `buffer_m`,
`refresh`. No `user` parameter exists; the API serves the session's account
only. There is no device choice either: the API merges the account's devices,
using the one with the most accurate fixes in each UTC hour. `202` and `400` pass through; `401`/`403` upstream become `401` here.

### Admin panel

`/admin` (`templates/admin.html`, `static/js/admin.js`, `static/css/admin.css`)
is a read-only troubleshooting page. It is not linked from the menu. Access is
decided by the API's `ADMIN_USERS` setting; other accounts get `401` from the
data endpoints and are sent back to the map.

| Endpoint | Proxies To | Description |
|----------|------------|-------------|
| `/admin/users` | `/api/admin/users` | Every account with its likely problems, last report per device, and rejected sign-ins for names that don't exist |
| `/admin/users/<name>` | `/api/admin/users/<name>` | One account, plus its imports |
| `/admin/users/<name>/fixes` | `/api/admin/users/<name>/fixes` | Data quality per device and day (`from`, `to`, max 7 days); positions only with `rows=1` |
| `/admin/users/<name>/track` | `/api/admin/users/<name>/track` | That account's `/me/track` response |

Positions load only when the admin presses a "Show" button. Usernames, device
names and client names in these responses come from whoever sent the request, so
`admin.js` only ever inserts them as text.

### Year in review ("Wrapped")

| Endpoint | Proxies To | Description |
|----------|------------|-------------|
| `/wrapped` | — | Story page (login required) |
| `/me/wrapped` | `/api/me/wrapped` | The session account's year; `year` forwarded |
| `/wrapped/group` | `/api/wrapped/group` | Group totals only (no usernames, small groups withheld) |

Both go through `_proxy_me`, so `202` (computing, with progress) passes
through and the page polls. The page waits at most 10 s for group totals
before showing a "still adding up" card instead.

### Imported history

| Endpoint | Method | Proxies To | Description |
|----------|--------|------------|-------------|
| `/imports` | GET | `/api/me/imports` | Imports on file for the session's account |
| `/imports` | POST | `/api/me/imports` | Add an import. Body is the raw file, streamed to the API in 1 MB chunks, never buffered here; `name` is the file name shown in the list |
| `/imports/<id>` | DELETE | `/api/me/imports/<id>` | Remove one import, leaving the others alone |

The Configure panel's "Import" tab takes any supported file, any number of
times; the API detects the format from the content. It accepts a Google Maps
Timeline export (phone "Export Timeline data" JSON or Takeout `Records.json`)
and the photo location files described below. Each import is stored on its own
and they are combined only when the track is computed: where files of
the same kind overlap, each UTC day comes from the one with the most points. The tab lists every import and, from each track
response's `imports` field (keyed by format, not by import), how many points
are on the map and how many were skipped.

Timeline points fold into the same server-side track as the devices, skipping
any UTC day that has an OwnTracks fix. Photos are merged into `/me/track`
geometry, flights and stats, only for UTC days without an OwnTracks or Timeline
fix; Wrapped and all-roads leave them out. The photo route and flight cutoffs
are `PHOTOS_*` settings in the API.

After an upload or removal the page reloads all-time data; the API has dropped
its cached entries so the first load recomputes behind `202`. An account with
an import but no reporting device still gets a map instead of the setup guide.

Two scripts save photo times and coordinates, without the images, in one shared
format (`whib-google-photos`):

- `scripts/google-photos-export.js` is pasted into the console on photos.google.com.
- `scripts/icloud-photos-export.js` runs in Terminal with `osascript -l JavaScript`
  and reads a Mac's Photos library (`Photos.sqlite`) read-only.

### iOS location recording

The iOS app can record and upload location itself (`ios/WhereHaveIBeen/Services/Location/`,
ported from OwnTracks iOS, MIT). It POSTs OwnTracks `location` messages to the
recorder's `/pub` as device `whib-<suffix>`. OwnTracks can keep running next to
it: in each UTC hour the API uses whichever device has the most accurate fixes
(ties go to `whib-*`) for the track, heatmap, Wrapped and all-roads, so nothing
is doubled and either app fills the hours the other missed. The current hour
shows right away and may switch source until 30 min after it ends. In move mode the
app keeps significant-change and visit monitoring on alongside continuous
updates, so iOS relaunches it if it is terminated (not if force-quit).

### Frontend Authentication Flow

```
Page Load (index.html)
    │
    ├─> getUserSettings()           # Load saved settings from /get_settings
    │
    └─> getUsersAndDevices()        # Validate session via /usersdevices
            │
            ├── Success ──> loggedIn = true
            │               closeForm()
            │               runTasks()  # Fetch and display location data
            │
            └── Failure ──> loggedIn = false
                            openForm()  # Show login form
```

**Key Frontend Files:**
- `logIn.js` - Session validation, settings load/save
- `manageData.js` - `/me/*` requests with 202 polling, stats state
- `drawOnMap.js` - Leaflet rendering

### Caching

There is no application-level browser cache. The API keeps one entry per
(user, devices, buffer, range) on the Mini and extends open-ended (all-time)
entries incrementally; closed ranges are recomputed after 24 h. Every `/me/*`
and `/all-roads` response relays the API's `ETag` and
`Cache-Control: private, no-cache`, and the proxy forwards `If-None-Match`,
so the browser's HTTP cache revalidates each load and gets a `304` when the
server confirms nothing changed. The page also keeps the last `/me/track`
response in memory for a minute so heatmap mode can reuse it for the stats
ribbon; Reload and "Recompute on server" bypass that. The Configure panel's
"Server" tab shows `computed_at` / `latest_tst` and offers "Recompute on
server" (`refresh=1`). On load the page deletes the legacy IndexedDB store
`WhereHaveIBeenCache` from earlier versions.

---

## Future: User Management API

*This section is a placeholder for the planned user management backend integration.*

### Planned Integration

A separate backend/API will be added to:
- Create new OwnTracks users
- Manage user accounts
- Integrate with OwnTracks user provisioning

### Integration Considerations

When implementing:
- **Admin Authentication** - Separate auth system from OwnTracks credentials
- **Permission Model** - Define admin vs regular user access levels
- **Session Extension** - May need `is_admin` flag in Flask session
- **API Layer** - New endpoints for user CRUD operations
