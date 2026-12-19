# Washy

[![Backend tests](https://github.com/Kriskata1705/Washy/actions/workflows/backend-tests.yml/badge.svg)](https://github.com/Kriskata1705/Washy/actions/workflows/backend-tests.yml)

**When should I wash my car?** Washy reads the 7-day weather forecast for where you are
and tells you the best day and hour to wash your car, so it stays clean as long as possible.

Every day gets a **Wash Score from 0 to 100**, with a best hour and plain-language reasons
("Dry weather in the coming days", "70% chance of rain on the 2nd day after washing").

Washy is an iOS app (SwiftUI) with a Python backend (FastAPI + PostgreSQL). It currently works
for locations in **Bulgaria**, and the app's interface is in Bulgarian.

<!-- Screenshots: replace these placeholders with real images, e.g. docs/screenshots/main.png -->
| Best day | 7-day forecast | Location fallback |
|:---:|:---:|:---:|
| _screenshot coming soon_ | _screenshot coming soon_ | _screenshot coming soon_ |

## Features

- **Wash Score 0–100** for each of the next 7 days, with the best hour to wash
- **Reasons** behind every score: rain risk, expected rain, wet roads, wind, frost, night washing
- **Clean days**: how many full dry days follow the suggested wash ("stays clean at least 5 days")
- **Confidence** (high / medium / low): days near the end of the forecast are marked as less certain
  and are never picked as the main recommendation
- **Frost protection**: washing is blocked at 0 °C or below (water freezes on locks and seals)
- **Your location** via GPS, with a Sofia fallback when permission is denied or you are outside Bulgaria
- **Night washing setting** for 24/7 car washes, remembered on the phone
- **Day details**: tap a day to see all its reasons and an hourly chart of the score, rain chance and temperature
- **Pull to refresh**, loading and error states, dark mode, no account needed

## Architecture

```mermaid
flowchart LR
    A["iOS app<br/>SwiftUI"] -- "GET /api/v1/forecast<br/>lat, lon, include_night,<br/>start_hour, end_hour" --> B["FastAPI<br/>Wash Score"]
    B -- "fresh forecast?" --> C[("PostgreSQL<br/>forecast cache")]
    B -- "cache miss" --> D["Open-Meteo<br/>weather API"]
    E["APScheduler<br/>every 10 min"] -- "refresh active cells" --> D
    E --> C
```

- **One forecast per grid cell.** Bulgaria is split into 0.1° × 0.1° cells (about 11 × 8 km).
  Everyone in the same cell shares one cached forecast, so Open-Meteo is called once per cell
  per hour instead of once per request.
- **Background refresh.** Every 10 minutes a job re-downloads forecasts for cells that someone
  requested in the last 24 hours, so users almost never wait for the weather service.
- **Graceful fallback.** If Open-Meteo is down, the API serves the last cached forecast
  instead of an error.
- **The phone only translates.** The API returns reason *codes* (`rain_risk`, `freezing`, ...);
  the app turns them into localized sentences.

## How the Wash Score works

For every candidate hour of a day (all day, or 08:00–18:00 when night washing is off),
the backend starts from 100 and subtracts penalties:

| Factor | Penalty |
|---|---|
| Rain probability in the next 5 days, as 24-hour blocks weighted 1.0 / 0.7 / 0.45 / 0.3 / 0.15 (the worst weighted block counts) | up to −70 |
| Expected precipitation in mm, weighted the same way | up to −20 |
| Rain in the last 6 hours (wet, muddy roads) | −10 |
| Snow ≥ 1 cm in the last 48 hours (salty, slushy roads) | −15 |
| Snow ≥ 1 cm in the first 48 hours after washing (roads salted again; the snow itself already counts as precipitation above) | −10 |
| Saharan dust in the first 48 hours ≥ 50 µg/m³ / ≥ 100 µg/m³ | −10 / −20 |
| Pollen / tree sap in the first 48 hours (worst species) ≥ 50 / ≥ 200 grains/m³ | −5 / −10 |
| Wind ≥ 20 km/h / ≥ 30 km/h (dust on a clean car) | −5 / −10 |
| Night hours (slower drying, morning dew) | −5 |
| Temperature ≤ 0 °C | score is 0 |

The day's score is its best hour (the earliest one on ties). Days past the end of the
forecast are treated as *unknown*, not as dry, so they get a moderate assumed rain risk.
Dust and pollen come from a separate API that covers only about 5 days (pollen: Europe only);
if it is down or has no value for an hour, the score is calculated without them.
Thunderstorms (WMO weather code 95) and hail (96/99) are not a penalty but a safety warning
on the day (`storm_warning`), counting only hours that have not passed yet.
Both APIs are asked for the last 2 days too (`past_days=2`), so the "last 6 / 48 hours"
checks can see last night's rain and yesterday's snow. These past hours are history only:
the response always starts today and has today + 6 days.
The algorithm lives in [`backend/app/services/wash_score.py`](backend/app/services/wash_score.py)
and is covered by unit tests.

## Tech stack

| | |
|---|---|
| **iOS** | Swift, SwiftUI, Observation (`@Observable`), async/await, CoreLocation, MapKit · iOS 26+ |
| **Backend** | Python 3.14, FastAPI, Pydantic Settings, httpx, APScheduler |
| **Database** | PostgreSQL 17 (Docker), SQLAlchemy 2, Alembic migrations |
| **Data** | [Open-Meteo](https://open-meteo.com/) hourly forecast + [Air Quality API](https://open-meteo.com/en/docs/air-quality-api) (Saharan dust and pollen, optional) |
| **Tests** | pytest |

## Run it locally

You need Docker, Python 3.14 and Xcode 27 (for the iOS app).

**1. Database**

```bash
cp .env.example .env          # then set your own password in .env
docker compose up -d          # starts PostgreSQL on localhost:5432
```

**2. Backend**

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt  # the app + test tools (a server needs only requirements.txt)
alembic upgrade head          # creates the tables
uvicorn app.main:app --reload # API on http://127.0.0.1:8000, docs at /docs
```

Try it:

```bash
curl "http://127.0.0.1:8000/api/v1/forecast?lat=42.70&lon=23.32"
```

```json
{
  "updated_at": "2026-12-03T09:42:17.512834Z",
  "days": [
    {
      "date": "2026-12-03",
      "score": 96,
      "best_hour": 14,
      "clean_days": 5,
      "clean_days_is_minimum": true,
      "confidence": "high",
      "reasons": [{ "code": "dry_ahead", "value": null, "days_ahead": null }],
      "hours": [
        { "hour": 9, "score": null, "temperature": 3.1, "precipitation_probability": 0,
          "precipitation": 0.0, "wind_speed": 6.2, "dust": 0.0, "pollen": 0.0 },
        { "hour": 14, "score": 96, "temperature": 8.4, "precipitation_probability": 5,
          "precipitation": 0.0, "wind_speed": 9.0, "dust": 1.0, "pollen": 12.0 }
      ],
      "storm_warning": null
    }
  ]
}
```

`hours` has every hour of the day (24 entries, abbreviated above) for the app's hourly chart.
`score` is what washing at that hour would get, or `null` for hours that can't be chosen
(already past, or outside the allowed washing hours).
`storm_warning` is `null` or `{"kind": "hail" | "thunderstorm", "hour": 16}`: hail wins when
both are forecast, and `hour` is the first hour of the day it happens.

Optional query parameters for the user's settings:

| Parameter | Values | Meaning |
|---|---|---|
| `include_night` | `true` (default) / `false` | `true`: all 24 hours (24/7 car washes); `false`: daytime only, 08:00–17:59 |
| `start_hour` | `0`–`23` | First hour the user can wash (inclusive) |
| `end_hour` | `1`–`24` | End of the washing window (**exclusive**), must be greater than `start_hour` |

`start_hour` and `end_hour` go together: `start_hour=8&end_hour=20` means 08:00–19:59.
When given, they replace `include_night` (night hours inside the window still get the
small night penalty). Giving only one of them, `end_hour <= start_hour` or values out
of range returns **422**. Without them the API behaves exactly as with `include_night` alone.

**3. Tests**

```bash
cd backend
pytest
```

The tests need neither Docker nor internet: the database and Open-Meteo are replaced
with small fakes, so they also run without a `.env` file.

**4. iOS app**

Open `ios/Washy/Washy.xcodeproj` in Xcode, choose an iPhone simulator and press **⌘R**.
The simulator reaches the backend at `127.0.0.1:8000`. To try other places, set a location in
the simulator via **Features → Location → Custom Location…**

## Project structure

```
backend/
  app/
    main.py             FastAPI app, health check, scheduler start/stop
    routers/            HTTP endpoints
    services/           Wash Score, weather client, forecast cache, background refresh
    models/             SQLAlchemy models
    core/               settings (.env), database session, scheduler
  alembic/              database migrations
  tests/                pytest tests (Wash Score, cache, background refresh, API)
ios/Washy/Washy/
  ContentView.swift     screens: best day, 7-day list, error state, settings menu
  DayDetailView.swift   one day: all reasons and an hourly Wash Score chart
  ForecastViewModel.swift   screen state, location + forecast loading
  ForecastService.swift     API client
  LocationService.swift     GPS location and city name
  DayScore.swift            data model matching the API's JSON
  ReasonText.swift          reason codes → Bulgarian sentences
docker-compose.yml      PostgreSQL for local development
```

## Roadmap

- [ ] Manual city search
- [x] Hourly chart for a selected day
- [ ] Car wash map
- [ ] "Tomorrow is a great day to wash" notifications
- [ ] Home screen widget
- [ ] English interface
