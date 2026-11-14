from fastapi import APIRouter, HTTPException, Query
from app.services.weather import WeatherServiceError, fetch_forecast


# A router groups related endpoints. All URLs here start with the prefix.
# "tags" groups them under a "forecast" section in /docs.
router = APIRouter(prefix="/api/v1/forecast", tags=["forecast"])


@router.get('/raw')
def get_raw_forecast(
    # Query(...) means the parameter is required.
    # ge/le (greater/less or equal) limit the values to Bulgaria's borders;
    # FastAPI automatically returns 422 for coordinates outside them.
    lat: float = Query(..., ge=41.2, le=44.3, description="Latitude (Bulgaria only)"),
    lon: float = Query(..., ge=22.3, le=28.7, description="Longitude (Bulgaria only)"),
):
    """Temporary endpoint: returns the raw Open-Meteo forecast for debugging."""
    try:
        return fetch_forecast(lat, lon)
    except WeatherServiceError as exc:
        raise HTTPException(status_code=502, detail="Weather service unavailable")
