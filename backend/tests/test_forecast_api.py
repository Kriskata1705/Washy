from datetime import UTC, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.exc import OperationalError

import app.main
from app.core.database import get_db
from app.main import app as fastapi_app
from app.routers import forecast
from app.services import forecast_cache
from app.services.forecast_cache import CachedForecast
from app.services.weather import WeatherServiceError

HOURS_IN_WEEK = 7 * 24

SOFIA = {"lat": 42.70, "lon": 23.32}

# When our fake forecast was "downloaded". Microseconds included on purpose:
# the iOS app must decode this exact format ("2026-12-16T10:15:30.123456Z").
FETCHED_AT = datetime(2026, 12, 16, 10, 15, 30, 123456, tzinfo=UTC)


def make_raw_from_today(past_days: int = 0) -> dict:
    """A dry, calm 7-day forecast starting today at midnight (Bulgarian time).
    The endpoint compares the forecast with the real current time,
    so the fake forecast must start today, not on a fixed date.
    past_days > 0 adds that many days of history before today,
    like the real Open-Meteo answer (weather.PAST_DAYS).
    """
    today = datetime.now(ZoneInfo("Europe/Sofia")).replace(
        hour=0, minute=0, second=0, microsecond=0, tzinfo=None
    )
    first = today - timedelta(days=past_days)
    count = HOURS_IN_WEEK + past_days * 24
    times = [first + timedelta(hours=i) for i in range(count)]
    return {
        "hourly": {
            "time": [t.strftime("%Y-%m-%dT%H:%M") for t in times],
            "temperature_2m": [12.0] * count,
            "precipitation_probability": [0] * count,
            "precipitation": [0.0] * count,
            "wind_speed_10m": [5.0] * count,
        }
    }


class FakeSession:
    """Stands in for the database session in /health.
    With fail=True it raises the same error SQLAlchemy raises
    when PostgreSQL cannot be reached.
    """

    def __init__(self, fail: bool = False):
        self.fail = fail

    def execute(self, statement):
        if self.fail:
            raise OperationalError("SELECT 1", {}, Exception("connection refused"))


class FakeCacheEntry:
    """Looks like a ForecastCache row, for tests that run the real cache logic."""

    def __init__(self, fetched_at: datetime):
        self.fetched_at = fetched_at
        self.data = make_raw_from_today()
        self.last_requested_at = fetched_at


class FakeCacheSession:
    """Just enough of a Session for get_forecast_cached: always finds `entry`."""

    def __init__(self, entry: FakeCacheEntry):
        self.entry = entry

    def scalar(self, statement):
        return self.entry

    def commit(self):
        pass


@pytest.fixture
def client(monkeypatch):
    """A test client that never touches PostgreSQL, Open-Meteo or the scheduler."""
    # The lifespan would start the background job, which talks to the database
    monkeypatch.setattr(app.main, "start_scheduler", lambda: None)
    monkeypatch.setattr(app.main, "stop_scheduler", lambda: None)
    # By default the forecast comes from our fake instead of the cache/Open-Meteo
    monkeypatch.setattr(
        forecast,
        "get_forecast_cached",
        lambda db, lat, lon: CachedForecast(make_raw_from_today(), FETCHED_AT),
    )
    # dependency_overrides makes FastAPI call our function instead of get_db
    fastapi_app.dependency_overrides[get_db] = lambda: FakeSession()

    # "with" runs the lifespan (start/stop), like a real server would
    with TestClient(fastapi_app) as test_client:
        yield test_client

    # Clean up, so overrides never leak into other tests
    fastapi_app.dependency_overrides.clear()


# /api/v1/forecast


def test_forecast_returns_update_time_and_days(client):
    response = client.get("/api/v1/forecast", params=SOFIA)

    assert response.status_code == 200
    body = response.json()
    assert set(body) == {"updated_at", "days"}
    # ISO 8601 in UTC; the iOS app's date decoder is tested against this format
    assert body["updated_at"] == "2026-12-16T10:15:30.123456Z"
    days = body["days"]
    assert isinstance(days, list)
    assert 1 <= len(days) <= 7
    first_day = days[0]
    assert 0 <= first_day["score"] <= 100
    assert "best_hour" in first_day
    assert "reasons" in first_day


def test_forecast_days_include_hourly_scores(client):
    days = client.get("/api/v1/forecast", params=SOFIA).json()["days"]

    for day in days:
        assert len(day["hours"]) == 24
    # Tomorrow is a full future day: every hour is a candidate (night included)
    tomorrow = days[1]
    first_hour = tomorrow["hours"][0]
    assert set(first_hour) == {
        "hour", "score", "temperature", "precipitation_probability",
        "precipitation", "wind_speed", "dust", "pollen",
    }
    assert all(h["score"] is not None for h in tomorrow["hours"])
    best = tomorrow["hours"][tomorrow["best_hour"]]
    assert best["score"] == tomorrow["score"]


def test_hourly_scores_are_null_at_night_when_night_washing_is_off(client):
    days = client.get(
        "/api/v1/forecast", params={**SOFIA, "include_night": "false"}
    ).json()["days"]

    tomorrow = days[1]
    for hour in tomorrow["hours"]:
        is_daytime = 8 <= hour["hour"] < 18
        assert (hour["score"] is not None) == is_daytime


def test_washing_window_limits_best_hour_and_hourly_scores(client):
    days = client.get(
        "/api/v1/forecast", params={**SOFIA, "start_hour": 10, "end_hour": 14}
    ).json()["days"]

    # Tomorrow is a full future day, so every hour of the window is possible
    tomorrow = days[1]
    assert tomorrow["best_hour"] in range(10, 14)
    for hour in tomorrow["hours"]:
        in_window = 10 <= hour["hour"] < 14
        assert (hour["score"] is not None) == in_window


def test_washing_window_overrides_include_night(client):
    days = client.get(
        "/api/v1/forecast",
        params={**SOFIA, "include_night": "false", "start_hour": 20, "end_hour": 24},
    ).json()["days"]

    assert days[1]["best_hour"] in range(20, 24)


def test_no_washing_window_behaves_as_before(client):
    without = client.get("/api/v1/forecast", params=SOFIA).json()
    with_defaults = client.get(
        "/api/v1/forecast", params={**SOFIA, "include_night": "true"}
    ).json()

    assert without == with_defaults
    # The old default: all 24 hours of every full future day are candidates
    assert all(
        all(h["score"] is not None for h in day["hours"]) for day in without["days"][1:]
    )


@pytest.mark.parametrize(
    "window",
    [
        {"start_hour": 14, "end_hour": 10},  # end before start
        {"start_hour": 10, "end_hour": 10},  # empty window
        {"start_hour": 10},                  # only one of the two
        {"end_hour": 14},
        {"start_hour": -1, "end_hour": 10},  # out of range
        {"start_hour": 24, "end_hour": 24},
        {"start_hour": 0, "end_hour": 25},
        {"start_hour": 0, "end_hour": 0},
    ],
)
def test_invalid_washing_window_returns_422(client, window):
    response = client.get("/api/v1/forecast", params={**SOFIA, **window})

    assert response.status_code == 422


def test_invalid_washing_window_explains_the_problem(client):
    only_start = client.get("/api/v1/forecast", params={**SOFIA, "start_hour": 10})
    reversed_window = client.get(
        "/api/v1/forecast", params={**SOFIA, "start_hour": 14, "end_hour": 10}
    )

    assert "together" in only_start.json()["detail"]
    assert "greater than start_hour" in reversed_window.json()["detail"]


def test_past_days_are_not_returned(client, monkeypatch):
    monkeypatch.setattr(
        forecast,
        "get_forecast_cached",
        lambda db, lat, lon: CachedForecast(make_raw_from_today(past_days=2), FETCHED_AT),
    )

    days = client.get("/api/v1/forecast", params=SOFIA).json()["days"]

    today = datetime.now(ZoneInfo("Europe/Sofia")).date()
    assert [day["date"] for day in days] == [
        (today + timedelta(days=i)).isoformat() for i in range(7)
    ]
    assert all(len(day["hours"]) == 24 for day in days)


def test_updated_at_is_converted_to_utc(client, monkeypatch):
    # PostgreSQL may return times in another offset, e.g. Bulgarian time (+02:00)
    sofia_time = datetime(2026, 12, 16, 12, 15, tzinfo=timezone(timedelta(hours=2)))
    monkeypatch.setattr(
        forecast,
        "get_forecast_cached",
        lambda db, lat, lon: CachedForecast(make_raw_from_today(), sofia_time),
    )

    response = client.get("/api/v1/forecast", params=SOFIA)
    assert response.json()["updated_at"] == "2026-12-16T10:15:00Z"


def test_stale_fallback_carries_the_old_updated_at(client, monkeypatch):
    """Open-Meteo is down: the real cache logic serves a 3-hour-old forecast,
    and the response must say it is 3 hours old (not "just now").
    """
    old_fetched_at = datetime.now(UTC).replace(microsecond=0) - timedelta(hours=3)

    def failing_fetch(lat, lon):
        raise WeatherServiceError("Open-Meteo is down")

    # Use the REAL get_forecast_cached, with a fake database and a broken Open-Meteo
    monkeypatch.setattr(forecast, "get_forecast_cached", forecast_cache.get_forecast_cached)
    monkeypatch.setattr(forecast_cache, "fetch_forecast", failing_fetch)
    entry = FakeCacheEntry(old_fetched_at)
    fastapi_app.dependency_overrides[get_db] = lambda: FakeCacheSession(entry)

    response = client.get("/api/v1/forecast", params=SOFIA)

    assert response.status_code == 200
    updated_at = datetime.fromisoformat(response.json()["updated_at"])
    assert updated_at == old_fetched_at
    assert len(response.json()["days"]) >= 1


def test_forecast_outside_bulgaria_returns_422(client):
    # London
    response = client.get("/api/v1/forecast", params={"lat": 51.5, "lon": -0.1})
    assert response.status_code == 422


def test_forecast_returns_502_when_weather_service_fails(client, monkeypatch):
    def failing_forecast(db, lat, lon):
        raise WeatherServiceError("Open-Meteo is down")

    monkeypatch.setattr(forecast, "get_forecast_cached", failing_forecast)

    response = client.get("/api/v1/forecast", params=SOFIA)
    assert response.status_code == 502
    assert response.json() == {"detail": "Weather service unavailable"}


# /api/v1/health


def test_health_is_ok_when_database_answers(client):
    response = client.get("/api/v1/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "database": "ok"}


def test_health_returns_503_when_database_is_down(client):
    fastapi_app.dependency_overrides[get_db] = lambda: FakeSession(fail=True)

    response = client.get("/api/v1/health")
    assert response.status_code == 503


def test_storm_warning_json_shape(client, monkeypatch):
    raw = make_raw_from_today()
    # Old cached data has no weather codes: every day gets null
    days = client.get("/api/v1/forecast", params=SOFIA).json()["days"]
    assert all("storm_warning" in d and d["storm_warning"] is None for d in days)

    # Hail tomorrow at 16:00, a thunderstorm the day after at 13:00
    raw["hourly"]["weather_code"] = [0] * HOURS_IN_WEEK
    raw["hourly"]["weather_code"][24 + 16] = 99
    raw["hourly"]["weather_code"][48 + 13] = 95
    raw["hourly"]["pollen"] = [None] * HOURS_IN_WEEK
    monkeypatch.setattr(
        forecast, "get_forecast_cached", lambda db, lat, lon: CachedForecast(raw, FETCHED_AT)
    )

    days = client.get("/api/v1/forecast", params=SOFIA).json()["days"]

    assert days[1]["storm_warning"] == {"kind": "hail", "hour": 16}
    assert days[2]["storm_warning"] == {"kind": "thunderstorm", "hour": 13}
    assert days[1]["hours"][0]["pollen"] == 0.0
