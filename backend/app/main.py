from fastapi import Depends, FastAPI, HTTPException
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.routers import forecast

# The main application object. Title and version appear in the docs at /docs.
app = FastAPI(title="Washy API", version="0.1.0")

# Register all endpoints from the forecast router
app.include_router(forecast.router)


@app.get("/api/v1/health")
def health(db: Session = Depends(get_db)):
    """Health check: confirms the API is running and can reach the database.

    Used by Docker, monitoring tools and us to quickly see if the server is alive.
    """
    try:
        # Simplest possible query: if it succeeds, the database is reachable
        db.execute(text("SELECT 1"))
    except SQLAlchemyError:
        # 503 Service Unavailable: the API works, but a service it needs does not
        raise HTTPException(status_code=503, detail="Database unavailable")
    return {"status": "ok", "database": "ok"}