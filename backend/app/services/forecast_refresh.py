import logging
from datetime import UTC, datetime, timedelta
from sqlalchemy import select
from app.core.database import SessionLocal
from app.models import ForecastCache
from app.services.forecast_cache import save_forecast
from app.services.weather import WeatherServiceError, fetch_forecast

logger = logging.getLogger(__name__)

# A cell is "active" if a user asked for it within this window
ACTIVE_WINDOW = timedelta(hours=24)

# Refresh forecasts older than this. The job runs every 10 minutes, so with
# 45 minutes no active forecast gets older than ~55 minutes: always within
# the 1-hour cache lifetime, so users never wait for Open-Meteo.
REFRESH_OLDER_THAN = timedelta(minutes=45)

def refresh_active_cells() -> int:
    """Background job: download fresh forecasts for cells people actually use.
    Runs outside any HTTP request, so it opens its own database session
    instead of using Depends(get_db). Returns how many cells were refreshed.
    """
    now = datetime.now(UTC)
    # "with" closes the session automatically at the end, even after an error
    with SessionLocal() as db:
        cells = db.execute(
            select(ForecastCache.grid_lat, ForecastCache.grid_lon).where(
                ForecastCache.last_requested_at >= now - ACTIVE_WINDOW,
                ForecastCache.fetched_at < now - REFRESH_OLDER_THAN,
            )
        ).all()
        refreshed = 0
        for grid_lat, grid_lon in cells:
            try:
                data = fetch_forecast(grid_lat, grid_lon)
            except WeatherServiceError:
                # One failed cell must not stop the others: log it and move on.
                # Users still get the old forecast from the cache meanwhile.
                logger.warning("Could not refresh cell %s, %s", grid_lat, grid_lon)
                continue
            # mark_requested=False: the job must not make cells look "active"
            save_forecast(db, grid_lat, grid_lon, data, mark_requested=False)
            refreshed += 1

    logger.info("Forecast refresh: %d of %d cells updated", refreshed, len(cells))
    return refreshed