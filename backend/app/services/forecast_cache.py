from datetime import UTC, datetime, timedelta
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session
from app.models import ForecastCache
from app.services.weather import WeatherServiceError, fetch_forecast

# How long a downloaded forecast stays fresh. Open-Meteo updates its models
# every hour or so, so downloading more often would not give better data.
CACHE_TTL = timedelta(hours=1)

# Size of a grid cell in degrees: 1 decimal place = 0.1° (about 11 x 8 km)
GRID_DECIMALS = 1


def to_grid(lat: float, lon: float) -> tuple[float, float]:
    """Snap coordinates to the center of their grid cell.
    Example: (42.6987, 23.3219) -> (42.7, 23.3)
    Everyone in the same cell gets the same cache key, and so the same forecast.
    """
    return round(lat, GRID_DECIMALS), round(lon, GRID_DECIMALS)


def get_forecast_cached(db: Session, lat: float, lon: float) -> dict:
    """Return the forecast for the cell, downloading it only when needed.
    1. Fresh entry in the cache (younger than CACHE_TTL) -> return it, no network call.
    2. Old or missing entry -> download from Open-Meteo and save it.
    3. Download failed but an old entry exists -> return the old one
       (a slightly outdated forecast is better than an error for the user).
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
        return entry.data

    # 2) Cache miss or stale entry: download for the CENTER of the cell,
    #    so every user in the cell really gets the same forecast
    try:
        data = fetch_forecast(grid_lat, grid_lon)
    except WeatherServiceError:
        # 3) Open-Meteo is down: fall back to the old forecast if we have one
        if entry is not None:
            return entry.data
        raise  # nothing saved for this cell: let the router return 502

    # "Upsert" = insert a new row, or update the existing one for this cell.
    # Done in one query, so two requests for the same cell at the same moment
    # cannot create duplicate rows (the UniqueConstraint guarantees it).
    statement = (
        insert(ForecastCache)
        .values(grid_lat=grid_lat, grid_lon=grid_lon, fetched_at=now, data=data)
        .on_conflict_do_update(
            index_elements=["grid_lat", "grid_lon"],
            set_={"fetched_at": now, "data": data},
        )
    )
    db.execute(statement)
    db.commit()
    return data