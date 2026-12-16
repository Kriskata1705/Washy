from datetime import UTC, datetime, timedelta

import pytest

from app.services import forecast_cache
from app.services.forecast_cache import (
    CACHE_TTL,
    MAX_STALE_AGE,
    CachedForecast,
    get_forecast_cached,
    to_grid,
)
from app.services.weather import WeatherServiceError

# A fixed "now", so the age of every cached entry is exact
NOW = datetime(2026, 11, 16, 12, 0, tzinfo=UTC)

OLD_DATA = {"forecast": "old"}
NEW_DATA = {"forecast": "new"}


# Fakes that replace the database and Open-Meteo


class FixedDatetime(datetime):
    """datetime whose now() always returns NOW."""

    @classmethod
    def now(cls, tz=None):
        return NOW


class FakeEntry:
    """Looks like a ForecastCache row, but lives only in memory."""

    def __init__(self, age: timedelta, data: dict = OLD_DATA):
        self.fetched_at = NOW - age
        self.data = data
        self.last_requested_at = NOW - timedelta(days=1)


class FakeSession:
    """Just enough of a SQLAlchemy Session for get_forecast_cached:
    db.scalar(...) returns the entry we chose, db.commit() is counted.
    """

    def __init__(self, entry: FakeEntry | None):
        self.entry = entry
        self.commits = 0

    def scalar(self, statement):
        return self.entry

    def commit(self):
        self.commits += 1


@pytest.fixture
def calls(monkeypatch):
    """Replace the clock, Open-Meteo and the database upsert with fakes.
    Returns a dict that records what was called, so tests can check it.
    By default the download succeeds; a test can set calls["fail"] = True.
    """
    record = {"fetched": [], "saved": [], "fail": False}

    def fake_fetch(lat, lon):
        record["fetched"].append((lat, lon))
        if record["fail"]:
            raise WeatherServiceError("Open-Meteo is down")
        return NEW_DATA

    def fake_save(db, grid_lat, grid_lon, data, *, mark_requested):
        record["saved"].append((grid_lat, grid_lon, data, mark_requested))
        return NOW  # the real save_forecast returns the fetched_at it stored

    # monkeypatch swaps the names inside forecast_cache only for this test
    # and puts the real ones back afterwards
    monkeypatch.setattr(forecast_cache, "datetime", FixedDatetime)
    monkeypatch.setattr(forecast_cache, "fetch_forecast", fake_fetch)
    monkeypatch.setattr(forecast_cache, "save_forecast", fake_save)
    return record


# to_grid


def test_to_grid_rounds_to_one_decimal():
    assert to_grid(42.6987, 23.3219) == (42.7, 23.3)


def test_to_grid_puts_nearby_points_in_the_same_cell():
    assert to_grid(42.71, 23.33) == to_grid(42.69, 23.27)


# get_forecast_cached


def test_fresh_entry_is_returned_without_calling_open_meteo(calls):
    entry = FakeEntry(age=CACHE_TTL - timedelta(minutes=1))
    db = FakeSession(entry)

    assert get_forecast_cached(db, 42.70, 23.32) == CachedForecast(OLD_DATA, entry.fetched_at)
    assert calls["fetched"] == []
    assert calls["saved"] == []
    # The cell is still remembered as "requested by a user just now"
    assert entry.last_requested_at == NOW
    assert db.commits == 1


def test_stale_entry_is_downloaded_again_and_saved(calls):
    db = FakeSession(FakeEntry(age=CACHE_TTL + timedelta(minutes=1)))

    # A fresh download is stamped with the time it was saved
    assert get_forecast_cached(db, 42.6987, 23.3219) == CachedForecast(NEW_DATA, NOW)
    # Downloaded for the CENTER of the cell, not the exact user location
    assert calls["fetched"] == [(42.7, 23.3)]
    assert calls["saved"] == [(42.7, 23.3, NEW_DATA, True)]


def test_missing_entry_is_downloaded_and_saved(calls):
    db = FakeSession(None)

    assert get_forecast_cached(db, 42.70, 23.32) == CachedForecast(NEW_DATA, NOW)
    assert calls["saved"] == [(42.7, 23.3, NEW_DATA, True)]


def test_failed_download_falls_back_to_a_recent_stale_entry(calls):
    calls["fail"] = True
    entry = FakeEntry(age=timedelta(hours=3))
    db = FakeSession(entry)

    result = get_forecast_cached(db, 42.70, 23.32)
    assert result.data == OLD_DATA
    # The fallback keeps its OLD download time, so the app can show it is 3 hours old
    assert result.fetched_at == NOW - timedelta(hours=3)
    assert calls["saved"] == []
    assert entry.last_requested_at == NOW


def test_failed_download_with_a_too_old_entry_raises(calls):
    calls["fail"] = True
    db = FakeSession(FakeEntry(age=MAX_STALE_AGE + timedelta(minutes=1)))

    with pytest.raises(WeatherServiceError):
        get_forecast_cached(db, 42.70, 23.32)


def test_failed_download_without_any_entry_raises(calls):
    calls["fail"] = True
    db = FakeSession(None)

    with pytest.raises(WeatherServiceError):
        get_forecast_cached(db, 42.70, 23.32)
