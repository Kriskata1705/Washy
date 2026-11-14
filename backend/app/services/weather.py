import httpx

OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast"

HOURLY_VARIABLES = [
    "temperature_2m",             # air temperature at 2 m height, °C
    "precipitation_probability",  # chance of rain/snow, %
    "precipitation",              # expected amount of rain/snow, mm
    "wind_speed_10m",             # wind speed at 10 m height, km/h
]

class WeatherServiceError(Exception):
    """Raised when the forecast cannot be fetched from Open-Meteo."""


def fetch_forecast(latitude: float, longitude: float) -> dict:
    """Fetch a 7-day hourly forecast for the given coordinates."""
    params = {
        'latitude': latitude,
        'longitude': longitude,
        'hourly': ','.join(HOURLY_VARIABLES),
        'forecast_days': 7,
        'timezone': 'Europe/Sofia',
    }
    try:
        # timeout: never let our API hang forever if Open-Meteo is slow
        response = httpx.get(OPEN_METEO_URL, params=params, timeout=10.0)
        # Turn HTTP error codes (4xx/5xx) into exceptions
        response.raise_for_status()
    except httpx.HTTPError as exc:
        # Wrap the low-level error in our own exception, so the rest of the app
        # does not need to know we use httpx
        raise WeatherServiceError("Could not fetch forecast from Open-Meteo") from exc
    return response.json()