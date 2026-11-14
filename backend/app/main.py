from fastapi import FastAPI, Depends, HTTPException
from sqlalchemy import text
from sqlalchemy.orm import Session
from sqlalchemy.exc import SQLAlchemyError
from app.core.database import get_db
from app.routers import forecast



app = FastAPI(title='Washy API', version='0.1.0')
app.include_router(forecast.router)


@app.get('/api/v1/health')
def health(db: Session = Depends(get_db)):
    """Health check: confirms the API is running and can reach the database.
       Used by Docker, monitoring tools and us to quickly see if the server is alive.
       """
    try:
        db.execute(text("SELECT 1;"))
    except SQLAlchemyError:
        # 503 Service Unavailable: the API works, but a service it needs does not
        raise HTTPException(status_code=404, detail="Database unavailable")
    return {"status": "ok"}
