from datetime import datetime
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.services.forecast_cache import get_forecast_cached
from app.services.wash_score import DayScore, calculate_wash_scores
from app.services.weather import WeatherServiceError, fetch_forecast

# A router groups related endpoints. All URLs here start with the prefix.
# "tags" groups them under a "forecast" section in /docs.
router = APIRouter(prefix="/api/v1/forecast", tags=["forecast"])


@router.get("", response_model=list[DayScore])
def get_forecast(
    # Query(...) means the parameter is required.
    # ge/le (greater/less or equal) limit the values to Bulgaria's borders;
    # FastAPI automatically returns 422 for coordinates outside them.
    lat: float = Query(..., ge=41.2, le=44.3, description="Latitude (Bulgaria only)"),
    lon: float = Query(..., ge=22.3, le=28.7, description="Longitude (Bulgaria only)"),
    # Optional user setting; default True = consider 24/7 car washes
    include_night: bool = Query(True, description="Also consider night hours (24/7 car washes)"),
    # Database session for the forecast cache (same Depends as in /health)
    db: Session = Depends(get_db),
):
    """Wash Score for each of the next 7 days, with the best hour and reasons."""
    try:
        # Uses the cached forecast for this grid cell when it is fresh
        raw = get_forecast_cached(db, lat, lon)
    except WeatherServiceError:
        # 502 Bad Gateway: our API works, but the external service it depends on failed
        raise HTTPException(status_code=502, detail="Weather service unavailable")

    # Open-Meteo times are Bulgarian local time without a timezone,
    # so "now" must be in the same format to compare them
    now = datetime.now(ZoneInfo("Europe/Sofia")).replace(tzinfo=None)
    return calculate_wash_scores(raw, now, include_night)


@router.get("/raw")
def get_raw_forecast(
    lat: float = Query(..., ge=41.2, le=44.3, description="Latitude (Bulgaria only)"),
    lon: float = Query(..., ge=22.3, le=28.7, description="Longitude (Bulgaria only)"),
):
    """Temporary endpoint: returns the raw Open-Meteo forecast for debugging."""
    try:
        return fetch_forecast(lat, lon)
    except WeatherServiceError:
        raise HTTPException(status_code=502, detail="Weather service unavailable")