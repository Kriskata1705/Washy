from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.exc import OperationalError

import app.main
from app.core.database import get_db
from app.main import app as fastapi_app
from app.routers import forecast
from app.services.weather import WeatherServiceError

HOURS_IN_WEEK = 7 * 24

SOFIA = {"lat": 42.70, "lon": 23.32}


def make_raw_from_today() -> dict:
    """A dry, calm 7-day forecast starting today at midnight (Bulgarian time).
    The endpoint compares the forecast with the real current time,
    so the fake forecast must start today, not on a fixed date.
    """
    today = datetime.now(ZoneInfo("Europe/Sofia")).replace(
        hour=0, minute=0, second=0, microsecond=0, tzinfo=None
    )
    times = [today + timedelta(hours=i) for i in range(HOURS_IN_WEEK)]
    return {
        "hourly": {
            "time": [t.strftime("%Y-%m-%dT%H:%M") for t in times],
            "temperature_2m": [12.0] * HOURS_IN_WEEK,
            "precipitation_probability": [0] * HOURS_IN_WEEK,
            "precipitation": [0.0] * HOURS_IN_WEEK,
            "wind_speed_10m": [5.0] * HOURS_IN_WEEK,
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


@pytest.fixture
def client(monkeypatch):
    """A test client that never touches PostgreSQL, Open-Meteo or the scheduler."""
    # The lifespan would start the background job, which talks to the database
    monkeypatch.setattr(app.main, "start_scheduler", lambda: None)
    monkeypatch.setattr(app.main, "stop_scheduler", lambda: None)
    # By default the forecast comes from our fake instead of the cache/Open-Meteo
    monkeypatch.setattr(forecast, "get_forecast_cached", lambda db, lat, lon: make_raw_from_today())
    # dependency_overrides makes FastAPI call our function instead of get_db
    fastapi_app.dependency_overrides[get_db] = lambda: FakeSession()

    # "with" runs the lifespan (start/stop), like a real server would
    with TestClient(fastapi_app) as test_client:
        yield test_client

    # Clean up, so overrides never leak into other tests
    fastapi_app.dependency_overrides.clear()


# /api/v1/forecast


def test_forecast_returns_a_list_of_days(client):
    response = client.get("/api/v1/forecast", params=SOFIA)

    assert response.status_code == 200
    days = response.json()
    assert isinstance(days, list)
    assert 1 <= len(days) <= 7
    first_day = days[0]
    assert 0 <= first_day["score"] <= 100
    assert "best_hour" in first_day
    assert "reasons" in first_day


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
