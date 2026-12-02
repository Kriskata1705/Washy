from dataclasses import dataclass, field
from datetime import date, datetime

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


def parse_hourly(raw: dict) -> list[HourlyWeather]:
    """Convert Open-Meteo's parallel lists into a list of HourlyWeather objects.

    Open-Meteo returns one list per variable (time, temperature, ...) where
    index i in every list belongs to the same hour. zip() walks them together.
    """
    hourly = raw["hourly"]
    return [
        HourlyWeather(
            time=datetime.fromisoformat(time),
            temperature=temperature,
            # "or 0" protects us if Open-Meteo returns null for a value
            precipitation_probability=probability or 0,
            precipitation=precipitation or 0.0,
            wind_speed=wind or 0.0,
        )
        for time, temperature, probability, precipitation, wind in zip(
            hourly["time"],
            hourly["temperature_2m"],
            hourly["precipitation_probability"],
            hourly["precipitation"],
            hourly["wind_speed_10m"],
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

    # 4) Wind blows dust onto a freshly washed car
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


def score_day(
    hours: list[HourlyWeather], day: date, now: datetime, include_night: bool = True
) -> DayScore:
    """Find the best hour to wash on the given day and return its score."""
    # User setting: 24/7 car washes allowed, or daytime washing only
    allowed_hours = WASH_HOURS if include_night else DAYTIME_HOURS

    candidates = [
        i
        for i, h in enumerate(hours)
        if h.time.date() == day and h.time.hour in allowed_hours and h.time >= now
    ]
    if not candidates:
        # Happens for today when all allowed washing hours have already passed
        return DayScore(
            date=day, score=0, best_hour=None, reasons=[Reason("too_late_today")]
        )

    best_index, best_score, best_reasons = candidates[0], -1, []
    for i in candidates:
        score, reasons = score_hour(hours, i)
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
    )


def calculate_wash_scores(
    raw: dict, now: datetime, include_night: bool = True
) -> list[DayScore]:
    """Main entry point: raw Open-Meteo forecast -> one DayScore per day.

    'now' is a parameter (instead of calling datetime.now() inside) so tests
    can pass any moment in time and always get the same result.
    'include_night' comes from the user's settings (24/7 or daytime only).
    """
    hours = parse_hourly(raw)
    days = sorted({h.time.date() for h in hours})
    return [score_day(hours, day, now, include_night) for day in days]