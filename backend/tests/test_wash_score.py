from datetime import date, datetime, timedelta

from app.services.wash_score import (
    DAYTIME_HOURS,
    WASH_HOURS,
    calculate_wash_scores,
    parse_hourly,
    score_hour,
)

# All fake forecasts start at midnight on this day and last 7 days,
# exactly like the real Open-Meteo response.
START = datetime(2026, 11, 16, 0, 0)
HOURS_IN_WEEK = 7 * 24


# Helpers that build fake Open-Meteo responses


def make_raw(temperature: float = 12.0, wind: float = 5.0) -> dict:
    """Build a fake 7-day forecast: dry, mild and calm unless we change it."""
    times = [START + timedelta(hours=i) for i in range(HOURS_IN_WEEK)]
    return {
        "hourly": {
            # Same text format Open-Meteo uses, e.g. "2026-11-16T08:00"
            "time": [t.strftime("%Y-%m-%dT%H:%M") for t in times],
            "temperature_2m": [temperature] * HOURS_IN_WEEK,
            "precipitation_probability": [0] * HOURS_IN_WEEK,
            "precipitation": [0.0] * HOURS_IN_WEEK,
            "wind_speed_10m": [wind] * HOURS_IN_WEEK,
            "snowfall": [0.0] * HOURS_IN_WEEK,
            "dust": [0.0] * HOURS_IN_WEEK,
        }
    }


def add_rain(raw: dict, day: int, probability: int = 90, mm: float = 1.0) -> dict:
    """Make the whole given day (0 = first day of the forecast) rainy."""
    for i in range(day * 24, (day + 1) * 24):
        raw["hourly"]["precipitation_probability"][i] = probability
        raw["hourly"]["precipitation"][i] = mm
    return raw


def score_for(results, day_index: int):
    """Return the DayScore for the given day (0 = first day of the forecast)."""
    return results[day_index]


def reason_codes(day_score) -> list[str]:
    """Only the codes of the reasons, which makes assertions short and readable."""
    return [reason.code for reason in day_score.reasons]


#parse_hourly


def test_parse_hourly_creates_one_object_per_hour():
    hours = parse_hourly(make_raw())
    assert len(hours) == HOURS_IN_WEEK
    assert hours[0].time == START
    assert hours[-1].time == START + timedelta(hours=HOURS_IN_WEEK - 1)


def test_parse_hourly_turns_missing_values_into_zero():
    raw = make_raw()
    # Open-Meteo sometimes returns null (None in Python) for a value
    raw["hourly"]["precipitation_probability"][0] = None
    raw["hourly"]["precipitation"][0] = None
    first_hour = parse_hourly(raw)[0]
    assert first_hour.precipitation_probability == 0
    assert first_hour.precipitation == 0.0


#Basic scoring


def test_dry_calm_week_gives_a_perfect_first_day():
    results = calculate_wash_scores(make_raw(), now=START)
    first_day = score_for(results, 0)
    assert first_day.score == 100
    assert "dry_ahead" in reason_codes(first_day)
    assert first_day.confidence == "high"


def test_returns_one_result_per_forecast_day():
    results = calculate_wash_scores(make_raw(), now=START)
    assert len(results) == 7
    assert [r.date for r in results] == [date(2026, 11, 16) + timedelta(days=d) for d in range(7)]


def test_freezing_blocks_washing():
    results = calculate_wash_scores(make_raw(temperature=-2.0), now=START)
    first_day = score_for(results, 0)
    assert first_day.score == 0
    assert reason_codes(first_day) == ["freezing"]


def test_freezing_all_day_suggests_no_hour():
    # No hour is worth washing, so there is nothing to recommend
    first_day = score_for(calculate_wash_scores(make_raw(temperature=-2.0), now=START), 0)

    assert first_day.best_hour is None
    assert first_day.clean_days is None
    assert first_day.clean_days_is_minimum is False


def test_warm_hours_are_still_suggested_on_a_frosty_day():
    # Freezing everywhere except 12:00-14:00 on the first day
    raw = make_raw(temperature=-2.0)
    for i in range(12, 15):
        raw["hourly"]["temperature_2m"][i] = 5.0

    first_day = score_for(calculate_wash_scores(raw, now=START), 0)

    assert first_day.best_hour == 12
    assert first_day.score > 0
    assert first_day.clean_days is not None


def test_rain_tomorrow_gives_a_low_score():
    raw = add_rain(make_raw(), day=1, probability=90)
    # Daytime only: the best hour is 08:00, so the rain starting at midnight
    # falls inside the first 24 hours after washing (days_ahead == 1).
    # (With night hours allowed, washing at 00:00 would push it to day 2.)
    first_day = score_for(
        calculate_wash_scores(raw, now=START, allowed_hours=DAYTIME_HOURS), 0
    )

    assert first_day.score < 40
    rain = next(r for r in first_day.reasons if r.code == "rain_risk")
    assert rain.value == 90
    assert rain.days_ahead == 1


def test_rain_far_ahead_hurts_less_than_rain_tomorrow():
    rain_tomorrow = add_rain(make_raw(), day=1)
    rain_in_four_days = add_rain(make_raw(), day=4)

    score_tomorrow = score_for(calculate_wash_scores(rain_tomorrow, now=START), 0).score
    score_later = score_for(calculate_wash_scores(rain_in_four_days, now=START), 0).score

    assert score_later > score_tomorrow


def test_rain_in_the_last_hours_means_wet_roads():
    raw = make_raw()
    # Rain from 02:00 to 07:00 on the first day; the day after is dry
    for i in range(2, 8):
        raw["hourly"]["precipitation"][i] = 0.5

    # Check washing exactly at 08:00, right after the rain. (calculate_wash_scores
    # would avoid this and pick a later hour, which is the correct behaviour.)
    score, reasons = score_hour(parse_hourly(raw), index=8)

    assert "wet_roads" in [reason.code for reason in reasons]
    assert score == 90  # dry ahead, only the -10 wet roads penalty


def test_strong_wind_lowers_the_score():
    calm = score_for(calculate_wash_scores(make_raw(wind=5.0), now=START), 0)
    windy = score_for(calculate_wash_scores(make_raw(wind=35.0), now=START), 0)

    assert windy.score < calm.score
    assert "strong_wind" in reason_codes(windy)


# Day and night


def test_daytime_is_preferred_when_the_weather_is_the_same():
    first_day = score_for(calculate_wash_scores(make_raw(), now=START), 0)

    # Night hours get a small penalty, so the earliest daytime hour wins
    assert first_day.best_hour == DAYTIME_HOURS[0]


def test_night_is_chosen_when_it_is_clearly_better():
    raw = make_raw()
    # Heavy rain during the whole daytime of the first day (08:00-17:00),
    # dry before and after. Washing in the morning means rain right after;
    # washing in the evening after the rain is clearly better.
    for i in range(8, 18):
        raw["hourly"]["precipitation_probability"][i] = 95
        raw["hourly"]["precipitation"][i] = 2.0

    first_day = score_for(calculate_wash_scores(raw, now=START, allowed_hours=WASH_HOURS), 0)

    # 18:00 is the first hour after the rain; it counts as night
    assert first_day.best_hour == 18
    assert "night_wash" in reason_codes(first_day)


def test_daytime_only_setting_never_suggests_night_hours():
    results = calculate_wash_scores(make_raw(), now=START, allowed_hours=DAYTIME_HOURS)

    for day_score in results:
        assert day_score.best_hour in DAYTIME_HOURS


def test_custom_window_limits_the_best_hour_and_hourly_scores():
    # The user can wash only between 10:00 and 14:00 (end exclusive)
    results = calculate_wash_scores(make_raw(), now=START, allowed_hours=range(10, 14))

    for day_score in results:
        assert day_score.best_hour in range(10, 14)
        scored_hours = [h.hour for h in day_score.hours if h.score is not None]
        assert scored_hours == [10, 11, 12, 13]


def test_night_hours_inside_a_custom_window_keep_the_night_penalty():
    # A late window (20:00-23:59) lies fully in the night
    first_day = score_for(
        calculate_wash_scores(make_raw(), now=START, allowed_hours=range(20, 24)), 0
    )

    assert first_day.best_hour == 20
    assert "night_wash" in reason_codes(first_day)


def test_past_hours_are_not_suggested():
    # It is 15:30 on the first day: earlier hours are no longer possible
    now = START + timedelta(hours=15, minutes=30)
    first_day = score_for(calculate_wash_scores(make_raw(), now=now), 0)

    assert first_day.best_hour >= 16


def test_too_late_today_when_all_hours_have_passed():
    # Daytime-only user, and it is already 20:00
    now = START + timedelta(hours=20)
    first_day = score_for(
        calculate_wash_scores(make_raw(), now=now, allowed_hours=DAYTIME_HOURS), 0
    )

    assert first_day.best_hour is None
    assert reason_codes(first_day) == ["too_late_today"]


# Clean days


def test_clean_days_counts_dry_days_until_rain():
    # Wash on day 0; days 1 and 2 dry; rain on day 3 and later
    raw = make_raw()
    for day in range(3, 7):
        add_rain(raw, day=day)

    first_day = score_for(calculate_wash_scores(raw, now=START, allowed_hours=DAYTIME_HOURS), 0)

    # Washing at 08:00 on day 0: the 24-hour blocks after it are dry until
    # the block that reaches into day 3, so the car stays clean for 2 full days
    assert first_day.clean_days == 2
    assert first_day.clean_days_is_minimum is False


def test_clean_days_is_minimum_when_no_rain_is_forecast():
    first_day = score_for(calculate_wash_scores(make_raw(), now=START), 0)

    assert first_day.clean_days_is_minimum is True
    assert first_day.clean_days >= 6


# End of the forecast


def test_confidence_drops_towards_the_end_of_the_forecast():
    results = calculate_wash_scores(make_raw(), now=START)

    assert results[0].confidence == "high"
    assert results[-1].confidence == "low"


def test_unknown_weather_is_not_treated_as_dry():
    # In a completely dry week the last day sees almost no forecast after it.
    # It must NOT get a perfect score just because no rain is visible.
    results = calculate_wash_scores(make_raw(), now=START)

    assert results[-1].score < results[0].score
    assert "limited_forecast" in reason_codes(results[-1])
    # The assumed risk must not be reported as real rain
    assert "rain_risk" not in reason_codes(results[-1])


# Snow and road salt


def test_old_cached_forecast_without_snow_and_dust_still_works():
    # Forecasts cached before snowfall/dust were added don't have these keys
    raw = make_raw()
    del raw["hourly"]["snowfall"]
    del raw["hourly"]["dust"]

    hours = parse_hourly(raw)
    assert hours[0].snowfall == 0.0
    assert hours[0].dust == 0.0
    assert score_for(calculate_wash_scores(raw, now=START), 0).score == 100


def test_recent_snow_means_salty_roads():
    raw = make_raw()
    # 3 cm of snow during the first night (01:00-03:00), dry afterwards
    for i in range(1, 4):
        raw["hourly"]["snowfall"][i] = 1.0

    score, reasons = score_hour(parse_hourly(raw), index=30)  # next day, 06:00

    salty = next(r for r in reasons if r.code == "salty_roads")
    assert salty.value == 3.0
    assert score == 100 - 15 - 5  # salty roads, plus night washing (06:00)


def test_snow_older_than_two_days_is_ignored():
    raw = make_raw()
    raw["hourly"]["snowfall"][2] = 5.0

    _, reasons = score_hour(parse_hourly(raw), index=2 + 49)

    assert "salty_roads" not in [r.code for r in reasons]


def test_light_flurries_do_not_salt_the_roads():
    raw = make_raw()
    raw["hourly"]["snowfall"][2] = 0.5  # below the 1 cm limit

    _, reasons = score_hour(parse_hourly(raw), index=10)

    assert "salty_roads" not in [r.code for r in reasons]


def test_snow_soon_after_washing_lowers_the_score():
    raw = make_raw()
    # Snow in the second 24-hour block after washing at 08:00
    for i in range(8 + 30, 8 + 34):
        raw["hourly"]["snowfall"][i] = 1.0

    score, reasons = score_hour(parse_hourly(raw), index=8)

    snow = next(r for r in reasons if r.code == "snow_ahead")
    assert snow.value == 4.0
    assert snow.days_ahead == 2
    assert score == 90


# Saharan dust


def set_dust(raw: dict, start: int, end: int, value: float) -> dict:
    """Set the dust level for hours start..end-1."""
    for i in range(start, end):
        raw["hourly"]["dust"][i] = value
    return raw


def test_moderate_dust_gives_a_small_penalty():
    raw = set_dust(make_raw(), 8, 20, 60.0)

    score, reasons = score_hour(parse_hourly(raw), index=8)

    dust = next(r for r in reasons if r.code == "dust")
    assert dust.value == 60
    assert dust.days_ahead == 1
    assert score == 90


def test_strong_dust_episode_gives_a_bigger_penalty():
    # Peak of 150 µg/m³ on the second day after washing
    raw = set_dust(make_raw(), 8 + 30, 8 + 36, 150.0)

    score, reasons = score_hour(parse_hourly(raw), index=8)

    dust = next(r for r in reasons if r.code == "dust")
    assert dust.value == 150
    assert dust.days_ahead == 2
    assert score == 80


def test_dust_after_two_days_is_ignored():
    raw = set_dust(make_raw(), 8 + 48, 8 + 60, 200.0)

    score, reasons = score_hour(parse_hourly(raw), index=8)

    assert "dust" not in [r.code for r in reasons]
    assert score == 100


def test_missing_dust_values_count_as_no_dust():
    # The Air Quality API covers fewer days: the rest of the list is null
    raw = make_raw()
    raw["hourly"]["dust"] = [None] * HOURS_IN_WEEK

    assert score_for(calculate_wash_scores(raw, now=START), 0).score == 100


# Hourly data for the chart


def test_every_day_has_24_hours_with_weather():
    raw = make_raw(temperature=7.5, wind=11.0)
    add_rain(raw, day=1, probability=60, mm=0.4)
    results = calculate_wash_scores(raw, now=START)

    for day_score in results:
        assert [h.hour for h in day_score.hours] == list(range(24))
    rainy_hour = score_for(results, 1).hours[9]
    assert rainy_hour.temperature == 7.5
    assert rainy_hour.wind_speed == 11.0
    assert rainy_hour.precipitation_probability == 60
    assert rainy_hour.precipitation == 0.4


def test_hourly_score_is_none_for_hours_that_are_not_candidates():
    # Daytime-only user at 10:30 on the first day:
    # hours before 11:00 are past, hours from 18:00 are night
    now = START + timedelta(hours=10, minutes=30)
    first_day = score_for(calculate_wash_scores(make_raw(), now=now, allowed_hours=DAYTIME_HOURS), 0)

    scored_hours = [h.hour for h in first_day.hours if h.score is not None]
    assert scored_hours == list(range(11, 18))


def test_best_hour_score_equals_the_day_score():
    raw = make_raw()
    add_rain(raw, day=2)
    for day_score in calculate_wash_scores(raw, now=START):
        best = next(h for h in day_score.hours if h.hour == day_score.best_hour)
        assert best.score == day_score.score
        # And no other hour of the day scores higher
        assert max(h.score for h in day_score.hours if h.score is not None) == day_score.score


def test_hourly_scores_match_score_hour():
    raw = make_raw()
    add_rain(raw, day=1)
    first_day = score_for(calculate_wash_scores(raw, now=START), 0)

    hours = parse_hourly(raw)
    for i, hour in enumerate(first_day.hours):
        assert hour.score == score_hour(hours, i)[0]


def test_too_late_today_still_has_hours_without_scores():
    now = START + timedelta(hours=20)
    first_day = score_for(
        calculate_wash_scores(make_raw(), now=now, allowed_hours=DAYTIME_HOURS), 0
    )

    assert len(first_day.hours) == 24
    assert all(h.score is None for h in first_day.hours)


# Past days (history before today, from Open-Meteo's past_days)


def make_raw_with_history(past_days: int = 2) -> dict:
    """Like the real response with past_days=2: the same 7 days from START,
    plus `past_days` full days of dry, calm history before it.
    """
    raw = make_raw()
    history = past_days * 24
    first = START - timedelta(hours=history)
    past_times = [first + timedelta(hours=i) for i in range(history)]
    hourly = raw["hourly"]
    hourly["time"] = [t.strftime("%Y-%m-%dT%H:%M") for t in past_times] + hourly["time"]
    for key in ("temperature_2m", "precipitation_probability", "precipitation",
                "wind_speed_10m", "snowfall", "dust"):
        # Repeat the first hour's (dry, calm) value for every past hour
        hourly[key] = [hourly[key][0]] * history + hourly[key]
    return raw


# Index of START (today 00:00) in make_raw_with_history()
TODAY = 2 * 24


def test_past_days_are_never_returned():
    results = calculate_wash_scores(make_raw_with_history(), now=START + timedelta(hours=8))

    # Exactly today + 6 days, starting today, each with all 24 hours
    assert [d.date for d in results] == [
        START.date() + timedelta(days=i) for i in range(7)
    ]
    for day_score in results:
        assert [h.hour for h in day_score.hours] == list(range(24))


def test_dry_history_changes_nothing():
    # Lookahead, confidence and clean days look only forward,
    # so dry past days must give exactly the same result as no past days
    with_history = calculate_wash_scores(make_raw_with_history(), now=START)
    without_history = calculate_wash_scores(make_raw(), now=START)
    assert with_history == without_history


def test_snow_yesterday_evening_means_salty_roads_this_morning():
    raw = make_raw_with_history()
    # 3 cm of snow yesterday 20:00-22:00, dry since midnight
    for i in range(TODAY - 4, TODAY - 1):
        raw["hourly"]["snowfall"][i] = 1.0

    first_day = score_for(calculate_wash_scores(raw, now=START + timedelta(hours=8)), 0)

    assert first_day.date == START.date()
    salty = next(r for r in first_day.reasons if r.code == "salty_roads")
    assert salty.value == 3.0
    assert first_day.score == 100 - 15


def test_rain_at_23_yesterday_means_wet_roads_at_1_today():
    raw = make_raw_with_history()
    raw["hourly"]["precipitation"][TODAY - 1] = 0.5  # yesterday 23:00

    first_day = score_for(calculate_wash_scores(raw, now=START), 0)

    one_am = first_day.hours[1]
    assert one_am.hour == 1
    assert one_am.score == 100 - 10 - 5  # wet roads, plus night washing
    _, reasons = score_hour(parse_hourly(raw), index=TODAY + 1)
    assert "wet_roads" in [r.code for r in reasons]


def test_old_cached_forecast_from_yesterday_starts_today():
    # A stale fallback downloaded yesterday, before past_days existed:
    # it starts at midnight yesterday. Yesterday must not be returned.
    now = START + timedelta(days=1, hours=2)
    results = calculate_wash_scores(make_raw(), now=now)

    assert results[0].date == now.date()
    assert len(results) == 6  # what is left of the old 7 days


# Pollen


def set_pollen(raw: dict, start: int, end: int, value: float) -> dict:
    """Set the pollen level (worst species) for hours start..end-1."""
    raw["hourly"].setdefault("pollen", [0.0] * HOURS_IN_WEEK)
    for i in range(start, end):
        raw["hourly"]["pollen"][i] = value
    return raw


def test_moderate_pollen_gives_a_small_penalty():
    raw = set_pollen(make_raw(), 8, 20, 80.0)
    score, reasons = score_hour(parse_hourly(raw), index=8)

    pollen = next(r for r in reasons if r.code == "pollen")
    assert pollen.value == 80
    assert pollen.days_ahead == 1
    assert score == 100 - 5


def test_high_pollen_gives_a_bigger_penalty():
    # Peak on the second day after washing
    raw = set_pollen(make_raw(), 8 + 30, 8 + 36, 350.0)
    score, reasons = score_hour(parse_hourly(raw), index=8)

    pollen = next(r for r in reasons if r.code == "pollen")
    assert pollen.value == 350
    assert pollen.days_ahead == 2
    assert score == 100 - 10


def test_low_or_late_pollen_is_ignored():
    raw = set_pollen(make_raw(), 8, 20, 40.0)           # below moderate
    raw = set_pollen(raw, 8 + 48, 8 + 60, 500.0)        # after 48 hours
    score, reasons = score_hour(parse_hourly(raw), index=8)

    assert "pollen" not in [r.code for r in reasons]
    assert score == 100


def test_hour_scores_carry_pollen():
    raw = set_pollen(make_raw(), 0, 24, 12.5)
    raw["hourly"]["pollen"][3] = None
    first_day = score_for(calculate_wash_scores(raw, now=START), 0)

    assert first_day.hours[0].pollen == 12.5
    assert first_day.hours[3].pollen == 0.0


# Storm / hail warning


def set_codes(raw: dict, codes: dict[int, int]) -> dict:
    """Set WMO weather codes {hour_index: code}; the other hours are 0 (clear)."""
    raw["hourly"]["weather_code"] = [0] * HOURS_IN_WEEK
    raw["hourly"]["wind_gusts_10m"] = [10.0] * HOURS_IN_WEEK
    for index, code in codes.items():
        raw["hourly"]["weather_code"][index] = code
    return raw


def test_no_storm_means_no_warning():
    results = calculate_wash_scores(set_codes(make_raw(), {}), now=START)
    assert all(d.storm_warning is None for d in results)


def test_thunderstorm_warning_gives_the_first_hour():
    raw = set_codes(make_raw(), {24 + 15: 95, 24 + 17: 95})
    results = calculate_wash_scores(raw, now=START)

    warning = results[1].storm_warning
    assert warning.kind == "thunderstorm"
    assert warning.hour == 15
    assert results[0].storm_warning is None


def test_hail_wins_over_an_earlier_thunderstorm():
    raw = set_codes(make_raw(), {48 + 12: 95, 48 + 16: 99, 72 + 9: 96})
    results = calculate_wash_scores(raw, now=START)

    assert (results[2].storm_warning.kind, results[2].storm_warning.hour) == ("hail", 16)
    assert (results[3].storm_warning.kind, results[3].storm_warning.hour) == ("hail", 9)


def test_storm_earlier_today_does_not_warn():
    # Thunderstorm 09:00-09:59 today; now is 11:30, so it is over.
    # A storm in the current hour (11:00) still warns.
    now = START + timedelta(hours=11, minutes=30)
    raw = set_codes(make_raw(), {9: 96})
    assert calculate_wash_scores(raw, now=now)[0].storm_warning is None

    raw = set_codes(make_raw(), {9: 96, 11: 95})
    warning = calculate_wash_scores(raw, now=now)[0].storm_warning
    assert (warning.kind, warning.hour) == ("thunderstorm", 11)


def test_storm_warning_is_given_even_when_too_late_to_wash_today():
    raw = set_codes(make_raw(), {22: 95})
    first_day = calculate_wash_scores(
        raw, now=START + timedelta(hours=21), allowed_hours=DAYTIME_HOURS
    )[0]

    assert "too_late_today" in reason_codes(first_day)
    assert first_day.storm_warning.kind == "thunderstorm"


def test_old_cached_forecast_without_pollen_and_storm_data_still_works():
    raw = make_raw()
    for key in ("pollen", "weather_code", "wind_gusts_10m"):
        raw["hourly"].pop(key, None)

    hours = parse_hourly(raw)
    assert hours[0].pollen == 0.0
    assert hours[0].weather_code is None
    assert hours[0].wind_gusts == 0.0
    results = calculate_wash_scores(raw, now=START)
    assert results[0].score == 100
    assert all(d.storm_warning is None for d in results)
