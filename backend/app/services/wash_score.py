from dataclasses import dataclass, field
from datetime import date, datetime, timedelta

# --- Tunable settings of the algorithm ---
WASH_HOURS = range(0, 24)     # candidate hours: all day, for 24/7 car washes
DAYTIME_HOURS = range(8, 18)  # preferred hours: daylight helps the car dry
NIGHT_PENALTY = 5             # small penalty so night is chosen only if clearly better
PAST_HOURS = 6                # how far back we check for rain (wet, muddy roads)
FREEZING_C = 0.0              # at or below this temperature washing is blocked

# How much rain on each day after washing matters (day 1, day 2, ... day 5).
# Rain tomorrow ruins a wash; rain in 5 days matters little, because the
# forecast is less reliable that far ahead and the car gets dusty anyway.
LOOKAHEAD_DAY_WEIGHTS = [1.0, 0.7, 0.45, 0.3, 0.15]
LOOKAHEAD_HOURS = 24 * len(LOOKAHEAD_DAY_WEIGHTS)  # 120 hours = 5 days

# A 24-hour period counts as "dry" (car stays clean) only below both limits
DRY_DAY_MAX_MM = 0.3            # total rain/snow in mm
DRY_DAY_MAX_PROBABILITY = 40    # highest hourly chance of rain in %

# When the forecast ends before the 5-day window does, we don't know the weather.
# Unknown is not the same as dry, so we assume a moderate chance of rain.
UNKNOWN_DAY_PROBABILITY = 35

# Snow. Open-Meteo's "precipitation" already contains snow as melted water,
# so snow ahead is already counted in the rain risk and the mm penalty.
# We do NOT convert snowfall cm to mm and add it again (that would count it
# twice). The extra snow penalties below are about road salt and slush:
# after snow, roads stay salty and slushy for days, which dirties a car much
# faster than rain-wet roads that dry within hours.
SNOW_MIN_CM = 1.0         # less than ~1 cm usually melts without salting the roads
SALT_PAST_HOURS = 48      # snow in the last 2 days -> roads are still salty
SALTY_ROADS_PENALTY = 15  # more than wet roads (-10): salt and slush last longer
SNOW_AHEAD_HOURS = 48     # snow in the first 2 days after washing
SNOW_AHEAD_PENALTY = 10   # on top of the rain penalties: salt will be spread again

# Saharan dust (µg/m³ near the ground, from the Air Quality API).
# Normal background in Bulgaria is about 0-20 µg/m³; Saharan dust episodes
# bring 50 to several hundred. From ~50 a fine yellow layer settles on a clean
# car; from ~100 it is clearly visible, and any rain turns it into "mud rain".
# We look at the first 48 hours, the same "most important" days as for rain.
DUST_HOURS = 48
DUST_MODERATE = 50        # µg/m³
DUST_MODERATE_PENALTY = 10
DUST_HIGH = 100           # µg/m³
DUST_HIGH_PENALTY = 20    # twice strong wind (-10): an episode lasts for days

# Pollen and tree sap (grains/m³ of the worst species, from the Air Quality API).
# Pollen is sticky: it glues onto a clean car and leaves yellow-green streaks,
# but unlike Saharan dust it is a thin layer that the next rinse removes, so
# the penalties stay half of dust's and well below the rain penalties.
# The limits follow the usual European pollen-level scales: about 50 grains/m³
# is "moderate/high" for most species (a light film after a day outside), and
# 200+ is "very high" (birch or grass in full bloom, visibly yellow cars).
# Same 48-hour window as dust: the first days after washing matter most.
POLLEN_HOURS = 48
POLLEN_MODERATE = 50      # grains/m³
POLLEN_MODERATE_PENALTY = 5
POLLEN_HIGH = 200         # grains/m³
POLLEN_HIGH_PENALTY = 10

# Storm warning (WMO weather codes from Open-Meteo). This is a safety warning
# for the day, not a score penalty: hail can dent the car and a thunderstorm
# is no time to be out washing. The rain itself is already in the score.
THUNDERSTORM_CODES = {95}
HAIL_CODES = {96, 99}  # thunderstorm with slight / heavy hail

# Confidence of a score depends on how many hours of forecast we can see after washing
HIGH_CONFIDENCE_HOURS = 72    # 3 days ahead: covers ~83% of the lookahead weight
MEDIUM_CONFIDENCE_HOURS = 24  # at least 1 day ahead


@dataclass
class HourlyWeather:
    """Weather for one hour, parsed from the Open-Meteo response."""
    time: datetime
    temperature: float
    precipitation_probability: float
    precipitation: float
    wind_speed: float
    snowfall: float = 0.0  # cm of fresh snow in this hour
    dust: float = 0.0      # Saharan dust near the ground, µg/m³
    pollen: float = 0.0    # worst pollen species, grains/m³
    weather_code: int | None = None  # WMO code (95/96/99 = thunderstorm)
    wind_gusts: float = 0.0          # km/h


@dataclass
class Reason:
    """Why a score is what it is. 'code' is translated by the iOS app (BG/EN).

    'value' holds the related number (e.g. 88 for 88% rain chance) and
    'days_ahead' tells when it happens (e.g. 2 = on the second day after washing).
    """
    code: str
    value: float | None = None
    days_ahead: int | None = None


@dataclass
class HourScore:
    """One hour of a day, for the app's hourly chart.

    'score' is the Wash Score washing at this hour would get, or None when the
    hour is not a candidate (already past, or night while night washing is off).
    The weather values are shown next to the score, so the user sees why.
    """
    hour: int                         # 0..23, Bulgarian local time
    score: int | None
    temperature: float                # °C
    precipitation_probability: float  # %
    precipitation: float              # mm
    wind_speed: float                 # km/h
    dust: float                       # µg/m³ (0 when the dust forecast has no value)
    pollen: float                     # grains/m³ (0 when the pollen forecast has no value)


@dataclass
class StormWarning:
    """A thunderstorm or hail is forecast on this day (safety warning).

    'kind' is "hail" or "thunderstorm"; 'hour' (0..23) is the first hour of
    the day it happens.
    """
    kind: str
    hour: int


@dataclass
class DayScore:
    """Final result for one day: the score of its best hour."""
    date: date
    score: int
    best_hour: int | None
    # How many full dry days follow washing at best_hour
    clean_days: int | None = None
    # True when the forecast ended before any rain was found,
    # so the real number may be higher ("at least N days")
    clean_days_is_minimum: bool = False
    # How reliable the score is: "high", "medium" or "low".
    # The app picks its main recommendation only from high/medium days.
    confidence: str = "low"
    reasons: list[Reason] = field(default_factory=list)
    # Every forecast hour of this day (24 for a full day), for the hourly chart
    hours: list[HourScore] = field(default_factory=list)
    # Thunderstorm/hail expected on this day (only hours not yet passed), or None
    storm_warning: StormWarning | None = None


def parse_hourly(raw: dict) -> list[HourlyWeather]:
    """Convert Open-Meteo's parallel lists into a list of HourlyWeather objects.

    Open-Meteo returns one list per variable (time, temperature, ...) where
    index i in every list belongs to the same hour. zip() walks them together.
    """
    hourly = raw["hourly"]
    # "snowfall", "dust", "pollen", "weather_code" and "wind_gusts_10m" were
    # added later: forecasts cached before that don't have them, so a missing
    # list counts as "none" until the scheduler refreshes the forecast.
    # (dust and pollen are also null for days the Air Quality API does not cover.)
    missing = [None] * len(hourly["time"])
    return [
        HourlyWeather(
            time=datetime.fromisoformat(time),
            temperature=temperature,
            # "or 0" protects us if Open-Meteo returns null for a value
            precipitation_probability=probability or 0,
            precipitation=precipitation or 0.0,
            wind_speed=wind or 0.0,
            snowfall=snowfall or 0.0,
            dust=dust or 0.0,
            pollen=pollen or 0.0,
            weather_code=code,
            wind_gusts=gusts or 0.0,
        )
        for (time, temperature, probability, precipitation, wind, snowfall, dust,
             pollen, code, gusts) in zip(
            hourly["time"],
            hourly["temperature_2m"],
            hourly["precipitation_probability"],
            hourly["precipitation"],
            hourly["wind_speed_10m"],
            hourly.get("snowfall") or missing,
            hourly.get("dust") or missing,
            hourly.get("pollen") or missing,
            hourly.get("weather_code") or missing,
            hourly.get("wind_gusts_10m") or missing,
            strict=True,  # raise an error if the lists have different lengths
        )
    ]


def split_into_days(hours: list[HourlyWeather]) -> list[list[HourlyWeather]]:
    """Split a list of hours into 24-hour blocks: [first 24 h], [next 24 h], ...

    Blocks count from the washing hour, not from midnight. The last block
    can be shorter than 24 hours when the forecast ends.
    """
    return [hours[i : i + 24] for i in range(0, len(hours), 24)]


def score_hour(hours: list[HourlyWeather], index: int) -> tuple[int, list[Reason]]:
    """Score washing the car at hours[index], from 0 (terrible) to 100 (perfect)."""
    current = hours[index]

    # Hard rule: never wash at or below freezing (water freezes on locks and seals)
    if current.temperature <= FREEZING_C:
        return 0, [Reason("freezing", current.temperature)]

    score = 100.0
    reasons: list[Reason] = []

    # The washing hour itself and the next 5 days, as 24-hour blocks.
    # The washing hour is included: rain while washing ruins the wash too.
    ahead = hours[index : index + LOOKAHEAD_HOURS]
    day_blocks = split_into_days(ahead)

    # 1) Rain probability, weighted by how far ahead it is.
    #    We keep the single worst day: e.g. 88% tomorrow (88 * 1.0 = 88)
    #    is worse than 90% in 4 days (90 * 0.3 = 27).
    worst_risk, worst_probability, worst_day = 0.0, 0, None
    worst_is_unknown = False
    weighted_mm = 0.0
    for day_number, weight in enumerate(LOOKAHEAD_DAY_WEIGHTS, start=1):
        # This day's hours, or an empty list if the forecast ended before it
        block = day_blocks[day_number - 1] if day_number <= len(day_blocks) else []
        known_probability = max((h.precipitation_probability for h in block), default=0)

        # Missing or incomplete day: don't assume dry weather
        is_unknown = len(block) < 24 and known_probability < UNKNOWN_DAY_PROBABILITY
        block_probability = UNKNOWN_DAY_PROBABILITY if is_unknown else known_probability

        weighted_risk = block_probability * weight
        if weighted_risk > worst_risk:
            worst_risk = weighted_risk
            worst_probability = block_probability
            worst_day = day_number
            worst_is_unknown = is_unknown
        # 2) Rain amount, also weighted: 1 mm tomorrow counts more than 1 mm in 4 days
        weighted_mm += sum(h.precipitation for h in block) * weight

    score -= worst_risk * 0.7  # up to -70 points
    # Report real rain only. An assumed (unknown) risk is already
    # explained by the "limited_forecast" reason added below.
    if worst_probability >= 30 and worst_risk >= 15 and not worst_is_unknown:
        reasons.append(Reason("rain_risk", worst_probability, days_ahead=worst_day))

    score -= min(weighted_mm * 10, 20)  # up to -20 points
    if weighted_mm >= 0.5:
        total_mm = sum(h.precipitation for h in ahead)
        reasons.append(Reason("expected_precipitation_mm", round(total_mm, 1)))

    # 3) Rain in the last hours means wet, muddy roads: the car gets dirty fast
    past = hours[max(0, index - PAST_HOURS) : index]
    past_mm = sum(h.precipitation for h in past)
    if past_mm >= 0.2:
        score -= 10
        reasons.append(Reason("wet_roads", round(past_mm, 1)))

    # 4) Recent snow means salted, slushy roads for days
    salt_past = hours[max(0, index - SALT_PAST_HOURS) : index]
    past_snow_cm = sum(h.snowfall for h in salt_past)
    if past_snow_cm >= SNOW_MIN_CM:
        score -= SALTY_ROADS_PENALTY
        reasons.append(Reason("salty_roads", round(past_snow_cm, 1)))

    # 5) Snow soon after washing: the roads will be salted again
    snow_window = hours[index : index + SNOW_AHEAD_HOURS]
    snow_ahead_cm = sum(h.snowfall for h in snow_window)
    if snow_ahead_cm >= SNOW_MIN_CM:
        score -= SNOW_AHEAD_PENALTY
        # The day (1 or 2) when the first snow falls
        first_snow = next(i for i, h in enumerate(snow_window) if h.snowfall > 0)
        reasons.append(
            Reason("snow_ahead", round(snow_ahead_cm, 1), days_ahead=first_snow // 24 + 1)
        )

    # 6) Saharan dust settles on a freshly washed car
    #    The worst hour counts (never empty: it contains at least the washing hour)
    dust_window = hours[index : index + DUST_HOURS]
    peak_dust = max(h.dust for h in dust_window)
    if peak_dust >= DUST_MODERATE:
        score -= DUST_HIGH_PENALTY if peak_dust >= DUST_HIGH else DUST_MODERATE_PENALTY
        # The day (1 or 2) of the worst dust
        peak_hour = next(i for i, h in enumerate(dust_window) if h.dust == peak_dust)
        reasons.append(Reason("dust", round(peak_dust), days_ahead=peak_hour // 24 + 1))

    # 7) Sticky pollen settles on a freshly washed car (same idea as dust)
    pollen_window = hours[index : index + POLLEN_HOURS]
    peak_pollen = max(h.pollen for h in pollen_window)
    if peak_pollen >= POLLEN_MODERATE:
        score -= POLLEN_HIGH_PENALTY if peak_pollen >= POLLEN_HIGH else POLLEN_MODERATE_PENALTY
        peak_hour = next(i for i, h in enumerate(pollen_window) if h.pollen == peak_pollen)
        reasons.append(
            Reason("pollen", round(peak_pollen), days_ahead=peak_hour // 24 + 1)
        )

    # 8) Wind blows dust onto a freshly washed car
    if current.wind_speed >= 30:
        score -= 10
        reasons.append(Reason("strong_wind", current.wind_speed))
    elif current.wind_speed >= 20:
        score -= 5
        reasons.append(Reason("windy", current.wind_speed))

    # Nothing bad found: tell the user why the score is good
    if not reasons:
        reasons.append(Reason("dry_ahead"))

    # Washing at night is possible (24/7 car washes), but the car dries slower
    # and morning dew settles on it, so daytime is slightly preferred.
    # Placed after the "dry_ahead" check, so night hours can still get "dry_ahead".
    if current.time.hour not in DAYTIME_HOURS:
        score -= NIGHT_PENALTY
        reasons.append(Reason("night_wash"))

    # Near the end of the 7-day forecast we cannot see 5 days ahead,
    # so the score is less certain (the iOS app can show this to the user)
    if len(ahead) < LOOKAHEAD_HOURS:
        reasons.append(Reason("limited_forecast", len(ahead)))

    # Keep the score between 0 and 100 and make it a whole number
    return round(max(0.0, min(100.0, score))), reasons


def count_clean_days(hours: list[HourlyWeather], index: int) -> tuple[int, bool]:
    """Count how many full dry days follow washing at hours[index].

    Uses the whole remaining forecast (not only 5 days).
    Returns (number_of_days, is_minimum). is_minimum is True when the forecast
    ended before any rain was found, so the car may stay clean even longer.
    """
    clean_days = 0
    for block in split_into_days(hours[index + 1 :]):
        if len(block) < 24:
            # Incomplete last block: not enough data to judge this day
            break
        total_mm = sum(h.precipitation for h in block)
        max_probability = max(h.precipitation_probability for h in block)
        if total_mm >= DRY_DAY_MAX_MM or max_probability >= DRY_DAY_MAX_PROBABILITY:
            # Rain found: we know the exact number of clean days
            return clean_days, False
        clean_days += 1
    # Forecast ended without rain: "at least" this many days
    return clean_days, True


def get_confidence(hours_ahead: int) -> str:
    """Rate how reliable a score is from how much forecast follows the washing hour."""
    if hours_ahead >= HIGH_CONFIDENCE_HOURS:
        return "high"
    if hours_ahead >= MEDIUM_CONFIDENCE_HOURS:
        return "medium"
    return "low"


def hour_score(weather: HourlyWeather, score: int | None) -> HourScore:
    """Pack one hour's weather and its Wash Score (None = not a candidate)."""
    return HourScore(
        hour=weather.time.hour,
        score=score,
        temperature=weather.temperature,
        precipitation_probability=weather.precipitation_probability,
        precipitation=weather.precipitation,
        wind_speed=weather.wind_speed,
        dust=weather.dust,
        pollen=weather.pollen,
    )


def find_storm(day_weather: list[HourlyWeather], now: datetime) -> StormWarning | None:
    """Warn about hail (first priority) or a thunderstorm on one day.

    Hours that have already ended are skipped, so a storm this morning does not
    warn in the evening. The current hour still counts (10:00 at 10:30).
    """
    upcoming = [h for h in day_weather if h.time + timedelta(hours=1) > now]
    for kind, codes in (("hail", HAIL_CODES), ("thunderstorm", THUNDERSTORM_CODES)):
        hit = next((h for h in upcoming if h.weather_code in codes), None)
        if hit is not None:
            return StormWarning(kind=kind, hour=hit.time.hour)
    return None


def score_day(
    hours: list[HourlyWeather],
    day: date,
    now: datetime,
    allowed_hours: range = WASH_HOURS,
) -> DayScore:
    """Find the best hour to wash on the given day and return its score.

    'allowed_hours' are the hours of the day the user can wash at
    (end exclusive, like any Python range), e.g. range(8, 20) for 08:00-19:59.
    """
    candidates = [
        i
        for i, h in enumerate(hours)
        if h.time.date() == day and h.time.hour in allowed_hours and h.time >= now
    ]
    # Score every candidate hour once: {index: (score, reasons)}.
    # Used both to pick the best hour and for the hourly chart below.
    scored = {i: score_hour(hours, i) for i in candidates}
    day_hours = [
        hour_score(hours[i], scored[i][0] if i in scored else None)
        for i, h in enumerate(hours)
        if h.time.date() == day
    ]
    storm_warning = find_storm([h for h in hours if h.time.date() == day], now)

    if not candidates:
        # Happens for today when all allowed washing hours have already passed
        return DayScore(
            date=day,
            score=0,
            best_hour=None,
            reasons=[Reason("too_late_today")],
            hours=day_hours,
            storm_warning=storm_warning,
        )

    best_index, best_score, best_reasons = candidates[0], -1, []
    for i in candidates:
        score, reasons = scored[i]
        # Strict ">" keeps the earliest hour on ties: washing earlier
        # gives the car more time to dry
        if score > best_score:
            best_index, best_score, best_reasons = i, score, reasons

    # Number of forecast hours available after the best washing hour
    hours_ahead = len(hours) - best_index - 1

    if best_score == 0:
        # Even the best hour is blocked (e.g. freezing all day) or hopeless:
        # there is no hour to recommend, and "clean days after washing" means
        # nothing when you shouldn't wash. The reasons still explain why.
        return DayScore(
            date=day,
            score=0,
            best_hour=None,
            confidence=get_confidence(hours_ahead),
            reasons=best_reasons,
            hours=day_hours,
            storm_warning=storm_warning,
        )

    clean_days, is_minimum = count_clean_days(hours, best_index)

    return DayScore(
        date=day,
        score=best_score,
        best_hour=hours[best_index].time.hour,
        clean_days=clean_days,
        clean_days_is_minimum=is_minimum,
        confidence=get_confidence(hours_ahead),
        reasons=best_reasons,
        hours=day_hours,
        storm_warning=storm_warning,
    )


def calculate_wash_scores(
    raw: dict, now: datetime, allowed_hours: range = WASH_HOURS
) -> list[DayScore]:
    """Main entry point: raw Open-Meteo forecast -> one DayScore per day.

    'now' is a parameter (instead of calling datetime.now() inside) so tests
    can pass any moment in time and always get the same result.
    'allowed_hours' comes from the user's settings: all day (24/7 car washes),
    daytime only, or the user's own washing window. Only these hours can be
    the best hour; the others get score None in the hourly chart.
    """
    # All hours stay in one list, including the past days Open-Meteo sends
    # (past_days in weather.py): score_hour looks back from an index, so wet
    # roads and salty roads at 06:00 today can see last night's rain and
    # yesterday's snow. Forecasts cached before past_days existed simply start
    # at midnight today, and the lookbacks see less history, as before.
    hours = parse_hourly(raw)
    # Past days are history only: never scored, never returned.
    # The response starts today, whatever the forecast starts with.
    days = sorted({h.time.date() for h in hours if h.time.date() >= now.date()})
    return [score_day(hours, day, now, allowed_hours) for day in days]