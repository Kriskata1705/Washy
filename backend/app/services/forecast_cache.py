from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session
from app.models import ForecastCache
from app.services.weather import WeatherServiceError, fetch_forecast

# How long a downloaded forecast stays fresh. Open-Meteo updates its models
# every hour or so, so downloading more often would not give better data.
CACHE_TTL = timedelta(hours=1)

# How old a cached forecast may be and still be served when Open-Meteo is down.
# A few hours old is still useful (the weather rarely changes that fast),
# but after 12 hours the rain timing can be clearly wrong, and telling the user
# "service unavailable" is more honest than giving a wrong recommendation.
MAX_STALE_AGE = timedelta(hours=12)

# Size of a grid cell in degrees: 1 decimal place = 0.1° (about 11 x 8 km)
GRID_DECIMALS = 1


@dataclass
class CachedForecast:
    """A forecast together with the moment it was downloaded from Open-Meteo.
    fetched_at lets the app show "updated 5 min ago", so an old fallback
    forecast (Open-Meteo down) is visible to the user instead of hidden.
    """
    data: dict
    fetched_at: datetime


def to_grid(lat: float, lon: float) -> tuple[float, float]:
    """Snap coordinates to the center of their grid cell.
    Example: (42.6987, 23.3219) -> (42.7, 23.3)
    Everyone in the same cell gets the same cache key, and so the same forecast.
    """
    return round(lat, GRID_DECIMALS), round(lon, GRID_DECIMALS)


def save_forecast(
    db: Session, grid_lat: float, grid_lon: float, data: dict, *, mark_requested: bool
) -> datetime:
    """Insert or update ("upsert") the forecast of one grid cell.
    mark_requested=True  -> a user asked for it: also update last_requested_at.
    mark_requested=False -> the background job refreshed it: leave last_requested_at
                            alone, so unused cells stop being refreshed after a while.
    The "*" in the signature forces callers to write mark_requested=... by name,
    which makes every call easy to read.
    Returns the saved fetched_at time.
    """
    now = datetime.now(UTC)
    # Values for a brand-new row (a new cell is always created by a user request)
    new_row = {
        "grid_lat": grid_lat,
        "grid_lon": grid_lon,
        "fetched_at": now,
        "data": data,
        "last_requested_at": now,
    }
    # Columns to change when the row for this cell already exists
    changes = {"fetched_at": now, "data": data}
    if mark_requested:
        changes["last_requested_at"] = now

    # One query for both cases, so two requests for the same cell at the same
    # moment cannot create duplicate rows (the UniqueConstraint guarantees it)
    statement = (
        insert(ForecastCache)
        .values(**new_row)
        .on_conflict_do_update(index_elements=["grid_lat", "grid_lon"], set_=changes)
    )
    db.execute(statement)
    db.commit()
    return now


def get_forecast_cached(db: Session, lat: float, lon: float) -> CachedForecast:
    """Return the forecast for the cell (and when it was downloaded),
    downloading it only when needed.
    1. Fresh entry in the cache (younger than CACHE_TTL) -> return it, no network call.
    2. Old or missing entry -> download from Open-Meteo and save it.
    3. Download failed but an old entry exists -> return the old one
       (a slightly outdated forecast is better than an error for the user),
       but only if it is not older than MAX_STALE_AGE.
    In every case we remember that a user just asked for this cell.
    """
    grid_lat, grid_lon = to_grid(lat, lon)
    now = datetime.now(UTC)
    entry = db.scalar(
        select(ForecastCache).where(
            ForecastCache.grid_lat == grid_lat,
            ForecastCache.grid_lon == grid_lon,
        )
    )

    # 1) Cache hit: the saved forecast is still fresh
    if entry is not None and now - entry.fetched_at < CACHE_TTL:
        entry.last_requested_at = now  # the cell is in use: keep it "active"
        db.commit()
        return CachedForecast(entry.data, entry.fetched_at)
    # 2) Cache miss or stale entry: download for the CENTER of the cell,
    #    so every user in the cell really gets the same forecast
    try:
        data = fetch_forecast(grid_lat, grid_lon)
    except WeatherServiceError:
        # 3) Open-Meteo is down: fall back to the old forecast if we have one
        #    and it is not too old to trust
        if entry is not None and now - entry.fetched_at <= MAX_STALE_AGE:
            entry.last_requested_at = now
            db.commit()
            # The OLD fetched_at goes with it, so the app can show its real age
            return CachedForecast(entry.data, entry.fetched_at)
        # Nothing saved for this cell, or it is too old:
        # re-raise the same error so the router returns 502
        raise

    fetched_at = save_forecast(db, grid_lat, grid_lon, data, mark_requested=True)
    return CachedForecast(data, fetched_at)