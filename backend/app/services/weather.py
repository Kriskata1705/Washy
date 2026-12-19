import logging

import httpx

logger = logging.getLogger(__name__)

OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast"
# Separate Open-Meteo service for air quality (CAMS model). It forecasts fewer
# days than the weather API (about 5 days of real values; the rest is null).
AIR_QUALITY_URL = "https://air-quality-api.open-meteo.com/v1/air-quality"

HOURLY_VARIABLES = [
    "temperature_2m",             # air temperature at 2 m height, °C
    "precipitation_probability",  # chance of rain/snow, %
    "precipitation",              # expected amount of rain/snow, mm (snow as melted water)
    "snowfall",                   # fresh snow, cm (for salty roads)
    "wind_speed_10m",             # wind speed at 10 m height, km/h
    "wind_gusts_10m",             # strongest gusts at 10 m height, km/h
    "weather_code",               # WMO code: 95 thunderstorm, 96/99 thunderstorm with hail
]

# Pollen species of the Air Quality API (grains/m³, Europe only, CAMS model).
# Sticky pollen and tree sap glue themselves onto a clean car in spring and
# summer. We keep only the worst species per hour: for the car it does not
# matter which plant the yellow layer comes from.
POLLEN_VARIABLES = [
    "alder_pollen",
    "birch_pollen",
    "grass_pollen",
    "mugwort_pollen",
    "olive_pollen",
    "ragweed_pollen",
]

FORECAST_DAYS = 7  # also the maximum the Air Quality API accepts
# Open-Meteo's forecast starts at midnight today, so in the morning the score
# could not see last night's rain or yesterday's snow. With past_days the
# response starts 2 days earlier (2 + 7 = 9 days of hours). These past hours
# are only history for the lookbacks (wet roads 6 h, salty roads 48 h);
# wash_score never scores or returns days before today.
PAST_DAYS = 2
TIMEZONE = "Europe/Sofia"


class WeatherServiceError(Exception):
    """Raised when the forecast cannot be fetched from Open-Meteo."""


def fetch_forecast(latitude: float, longitude: float) -> dict:
    """Fetch a 7-day hourly forecast (plus PAST_DAYS of history) for the coordinates.

    The Saharan dust forecast is merged in as hourly["dust"] (µg/m³) and the
    pollen forecast as hourly["pollen"] (grains/m³, worst species), so the
    rest of the app (cache, database, scoring) still gets one single dict.
    """
    params = {
        'latitude': latitude,
        'longitude': longitude,
        'hourly': ','.join(HOURLY_VARIABLES),
        'forecast_days': FORECAST_DAYS,
        'past_days': PAST_DAYS,
        'timezone': TIMEZONE,
    }
    try:
        # timeout: never let our API hang forever if Open-Meteo is slow
        response = httpx.get(OPEN_METEO_URL, params=params, timeout=10.0)
        # Turn HTTP error codes (4xx/5xx) into exceptions
        response.raise_for_status()
    except httpx.HTTPError as exc:
        # Log the real reason (e.g. "429 Too Many Requests" or a timeout): the API only
        # answers 502, so without this line the hosting logs would not say what failed
        logger.warning("Open-Meteo forecast request failed: %r", exc)
        if isinstance(exc, httpx.HTTPStatusError):
            # Open-Meteo explains a 429 in the body, e.g. which limit was hit
            # (minutely / hourly / daily) and when it resets
            logger.warning("Open-Meteo said: %s", exc.response.text[:300])
        # Wrap the low-level error in our own exception, so the rest of the app
        # does not need to know we use httpx
        raise WeatherServiceError("Could not fetch forecast from Open-Meteo") from exc

    forecast = response.json()
    air_by_time = fetch_air_quality(latitude, longitude)
    hourly = forecast["hourly"]
    # Line the air-quality values up with the weather hours by their time text.
    # Hours the air-quality forecast does not cover get None (scored as "none").
    hourly["dust"] = [air_by_time.get(time, {}).get("dust") for time in hourly["time"]]
    hourly["pollen"] = [air_by_time.get(time, {}).get("pollen") for time in hourly["time"]]
    return forecast


def max_pollen(values: list[float | None]) -> float | None:
    """The worst pollen species of one hour, or None when all are null."""
    known = [value for value in values if value is not None]
    return max(known) if known else None


def fetch_air_quality(latitude: float, longitude: float) -> dict[str, dict]:
    """Fetch dust and pollen as {"2026-12-16T08:00": {"dust": 12.0, "pollen": 3.0}, ...}.

    Both are a bonus, not a requirement: if the Air Quality API fails we log a
    warning and return an empty dict, so the weather forecast still works.
    """
    params = {
        'latitude': latitude,
        'longitude': longitude,
        'hourly': ','.join(['dust', *POLLEN_VARIABLES]),
        'forecast_days': FORECAST_DAYS,
        # Same past days and timezone as the weather call, so the time texts
        # match exactly and the past hours get their dust values too
        'past_days': PAST_DAYS,
        'timezone': TIMEZONE,
    }
    try:
        response = httpx.get(AIR_QUALITY_URL, params=params, timeout=10.0)
        response.raise_for_status()
        hourly = response.json()["hourly"]
        times = hourly["time"]
        # A species the API does not send (e.g. outside its season) counts as null
        species = [hourly.get(name) or [None] * len(times) for name in POLLEN_VARIABLES]
        return {
            time: {"dust": dust, "pollen": max_pollen(list(pollen))}
            for time, dust, *pollen in zip(times, hourly["dust"], *species, strict=True)
        }
    except (httpx.HTTPError, KeyError, TypeError, ValueError):
        # ValueError covers both invalid JSON and lists of different lengths
        logger.warning("Could not fetch dust/pollen forecast; scoring without them")
        return {}
