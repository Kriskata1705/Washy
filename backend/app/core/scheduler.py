import logging
from datetime import UTC, datetime
from apscheduler.schedulers.background import BackgroundScheduler
from app.services.forecast_refresh import refresh_active_cells

# APScheduler logs every single job run at INFO level; warnings are enough
logging.getLogger("apscheduler").setLevel(logging.WARNING)

# BackgroundScheduler runs jobs in a separate thread, so they never block
# the API from answering requests
scheduler = BackgroundScheduler(timezone="UTC")

def start_scheduler() -> None:
    """Register the background jobs and start the scheduler."""
    scheduler.add_job(
        refresh_active_cells,
        "interval",
        minutes=10,
        id="refresh_forecasts",
        replace_existing=True,
        max_instances=1,   # never run two refreshes at the same time
        coalesce=True,     # if runs were missed (e.g. laptop asleep), run once, not many times
        next_run_time=datetime.now(UTC),  # also run right away at startup
    )
    scheduler.start()

def stop_scheduler() -> None:
    """Stop the scheduler when the server shuts down."""
    scheduler.shutdown(wait=False)