from datetime import UTC, datetime

import pytest

from app.services import forecast_refresh
from app.services.forecast_refresh import (
    ACTIVE_WINDOW,
    REFRESH_OLDER_THAN,
    refresh_active_cells,
)
from app.services.weather import WeatherServiceError

# A fixed "now", so we can check the exact time limits used in the query
NOW = datetime(2026, 11, 16, 12, 0, tzinfo=UTC)

SOFIA = (42.7, 23.3)
VARNA = (43.2, 27.9)
PLOVDIV = (42.1, 24.7)


# Fakes that replace the database and Open-Meteo


class FixedDatetime(datetime):
    """datetime whose now() always returns NOW."""

    @classmethod
    def now(cls, tz=None):
        return NOW


class FakeResult:
    """What db.execute(...) returns: .all() gives the rows."""

    def __init__(self, rows):
        self.rows = rows

    def all(self):
        return self.rows


class FakeSession:
    """Pretends the database found exactly the given cells.
    It also keeps the SELECT statement, so a test can look inside it.
    "with SessionLocal() as db" needs __enter__ and __exit__.
    """

    def __init__(self, cells):
        self.cells = cells
        self.statement = None

    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        return False  # do not hide errors

    def execute(self, statement):
        self.statement = statement
        return FakeResult(self.cells)


@pytest.fixture
def fakes(monkeypatch):
    """Replace the clock, the database and Open-Meteo with fakes.
    Tests fill in record["cells"] (what the DB "finds") and
    record["failing"] (cells whose download fails) before running the job.
    """
    record = {"cells": [], "failing": set(), "saved": [], "session": None}

    def fake_session_local():
        record["session"] = FakeSession(record["cells"])
        return record["session"]

    def fake_fetch(lat, lon):
        if (lat, lon) in record["failing"]:
            raise WeatherServiceError("Open-Meteo is down")
        return {"cell": (lat, lon)}

    def fake_save(db, grid_lat, grid_lon, data, *, mark_requested):
        record["saved"].append(((grid_lat, grid_lon), mark_requested))

    monkeypatch.setattr(forecast_refresh, "datetime", FixedDatetime)
    monkeypatch.setattr(forecast_refresh, "SessionLocal", fake_session_local)
    monkeypatch.setattr(forecast_refresh, "fetch_forecast", fake_fetch)
    monkeypatch.setattr(forecast_refresh, "save_forecast", fake_save)
    return record


def test_query_selects_recently_requested_and_old_cells(fakes):
    refresh_active_cells()

    # Without a real database we check the query itself: its SQL text and
    # the two time limits that SQLAlchemy sends as parameters
    compiled = fakes["session"].statement.compile()
    sql = str(compiled)
    assert "last_requested_at >=" in sql
    assert "fetched_at <" in sql
    limits = set(compiled.params.values())
    assert limits == {NOW - ACTIVE_WINDOW, NOW - REFRESH_OLDER_THAN}


def test_every_selected_cell_is_refreshed(fakes):
    fakes["cells"] = [SOFIA, VARNA]

    assert refresh_active_cells() == 2
    assert [cell for cell, _ in fakes["saved"]] == [SOFIA, VARNA]


def test_one_failing_cell_does_not_stop_the_others(fakes):
    fakes["cells"] = [SOFIA, VARNA, PLOVDIV]
    fakes["failing"] = {VARNA}

    assert refresh_active_cells() == 2
    assert [cell for cell, _ in fakes["saved"]] == [SOFIA, PLOVDIV]


def test_refresh_does_not_mark_cells_as_requested(fakes):
    fakes["cells"] = [SOFIA, VARNA]

    refresh_active_cells()

    # mark_requested=False keeps unused cells from staying "active" forever
    assert [mark for _, mark in fakes["saved"]] == [False, False]
