from datetime import datetime
from sqlalchemy import DateTime, Float, UniqueConstraint, func
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column
from app.models.base import Base

class ForecastCache(Base):
    """One cached Open-Meteo forecast per grid cell.
    Bulgaria is split into cells of 0.1° x 0.1° (about 11 x 8 km).
    Everyone inside the same cell shares one forecast, so we call
    Open-Meteo once per cell per hour instead of once per request.
    """
    __tablename__ = "forecast_cache"
    __table_args__ = (UniqueConstraint("grid_lat", "grid_lon"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    # Center of the grid cell, coordinates rounded to 1 decimal place
    grid_lat: Mapped[float] = mapped_column(Float)
    grid_lon: Mapped[float] = mapped_column(Float)
    #when the forecast is downloaded
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    data: Mapped[dict] = mapped_column(JSONB)
    # When a USER last asked for this cell. The background job refreshes only
    # cells requested recently, and never updates this field itself
    # (otherwise every cell would look "active" forever).
    # server_default=func.now() fills existing rows with the current time
    # when the column is added, so the NOT NULL rule does not break them.
    last_requested_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )