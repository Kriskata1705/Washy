import httpx
import pytest

from app.services import weather
from app.services.weather import WeatherServiceError, fetch_forecast

# Fake Open-Meteo answers. The tests never call the real network:
# httpx.get is replaced by fake_get below.
TIMES = ["2026-12-16T00:00", "2026-12-16T01:00", "2026-12-16T02:00"]

WEATHER_JSON = {
    "hourly": {
        "time": TIMES,
        "temperature_2m": [5.0, 5.0, 5.0],
        "precipitation_probability": [0, 0, 0],
        "precipitation": [0.0, 0.0, 0.0],
        "snowfall": [0.0, 0.0, 0.0],
        "wind_speed_10m": [3.0, 3.0, 3.0],
    }
}

# The dust forecast is shorter: the last hour is missing on purpose
DUST_JSON = {"hourly": {"time": TIMES[:2], "dust": [12.0, 80.0]}}


def make_fake_get(dust_response):
    """Build a fake httpx.get that answers the weather and air-quality URLs."""

    def fake_get(url, params, timeout):
        request = httpx.Request("GET", url)
        if url == weather.OPEN_METEO_URL:
            return httpx.Response(200, json=WEATHER_JSON, request=request)
        if isinstance(dust_response, Exception):
            raise dust_response
        return httpx.Response(dust_response[0], json=dust_response[1], request=request)

    return fake_get


def test_dust_is_merged_by_time(monkeypatch):
    monkeypatch.setattr(weather.httpx, "get", make_fake_get((200, DUST_JSON)))

    forecast = fetch_forecast(42.7, 23.3)

    # Matched by time; the hour without a dust value gets None
    assert forecast["hourly"]["dust"] == [12.0, 80.0, None]


def test_forecast_works_when_the_dust_api_fails(monkeypatch, caplog):
    monkeypatch.setattr(weather.httpx, "get", make_fake_get(httpx.ConnectError("down")))

    forecast = fetch_forecast(42.7, 23.3)

    assert forecast["hourly"]["dust"] == [None, None, None]
    assert "dust" in caplog.text


def test_forecast_works_when_the_dust_api_returns_an_error(monkeypatch):
    monkeypatch.setattr(weather.httpx, "get", make_fake_get((503, {"error": True})))

    forecast = fetch_forecast(42.7, 23.3)

    assert forecast["hourly"]["dust"] == [None, None, None]


def test_weather_failure_still_raises(monkeypatch):
    def failing_get(url, params, timeout):
        raise httpx.ConnectError("down")

    monkeypatch.setattr(weather.httpx, "get", failing_get)

    with pytest.raises(WeatherServiceError):
        fetch_forecast(42.7, 23.3)


def test_both_apis_get_past_days_and_dust_merges_into_past_hours(monkeypatch):
    # Like the real answers with past_days: both start at midnight 2 days ago
    times = ["2026-12-14T00:00", "2026-12-14T01:00", "2026-12-16T00:00"]
    weather_json = {"hourly": {**WEATHER_JSON["hourly"], "time": times}}
    dust_json = {"hourly": {"time": times, "dust": [60.0, None, 5.0]}}
    sent_params = {}

    def fake_get(url, params, timeout):
        sent_params[url] = params
        answer = weather_json if url == weather.OPEN_METEO_URL else dust_json
        return httpx.Response(200, json=answer, request=httpx.Request("GET", url))

    monkeypatch.setattr(weather.httpx, "get", fake_get)

    forecast = fetch_forecast(42.7, 23.3)

    assert sent_params[weather.OPEN_METEO_URL]["past_days"] == 2
    assert sent_params[weather.AIR_QUALITY_URL]["past_days"] == 2
    assert forecast["hourly"]["time"] == times
    assert forecast["hourly"]["dust"] == [60.0, None, 5.0]


# Pollen (same Air Quality call as dust)


def test_pollen_is_the_worst_species_per_hour(monkeypatch):
    air_json = {
        "hourly": {
            "time": TIMES,
            "dust": [1.0, 2.0, 3.0],
            "alder_pollen": [10.0, None, None],
            "birch_pollen": [80.0, None, None],
            "grass_pollen": [5.0, 30.0, None],
            "mugwort_pollen": [None, None, None],
            "olive_pollen": [0.0, 1.0, None],
            # ragweed missing on purpose: counts as null
        }
    }
    sent_params = {}

    def fake_get(url, params, timeout):
        sent_params[url] = params
        answer = WEATHER_JSON if url == weather.OPEN_METEO_URL else air_json
        return httpx.Response(200, json=answer, request=httpx.Request("GET", url))

    monkeypatch.setattr(weather.httpx, "get", fake_get)

    forecast = fetch_forecast(42.7, 23.3)

    assert forecast["hourly"]["pollen"] == [80.0, 30.0, None]
    assert forecast["hourly"]["dust"] == [1.0, 2.0, 3.0]
    requested = sent_params[weather.AIR_QUALITY_URL]["hourly"].split(",")
    assert "dust" in requested and "birch_pollen" in requested
    # Storm data comes from the weather call
    weather_vars = sent_params[weather.OPEN_METEO_URL]["hourly"].split(",")
    assert "weather_code" in weather_vars and "wind_gusts_10m" in weather_vars


def test_pollen_is_none_when_the_air_quality_api_fails(monkeypatch):
    monkeypatch.setattr(weather.httpx, "get", make_fake_get(httpx.ConnectError("down")))

    forecast = fetch_forecast(42.7, 23.3)

    assert forecast["hourly"]["pollen"] == [None, None, None]
