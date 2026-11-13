from collections.abc import Generator
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker
from app.core.config import settings

# The engine manages a pool of connections to the database.
# It is created once when the app starts and reused for every request.
# pool_pre_ping=True tests each connection before using it, so a dropped
# connection (e.g. after the DB restarts) is replaced instead of causing an error.
engine = create_engine(settings.database_url, pool_pre_ping=True)

# Factory that creates new database sessions bound to our engine.
# autoflush=False: changes are sent to the DB only when we commit/flush explicitly.
# expire_on_commit=False: objects stay usable after commit without reloading.
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)

def get_db() -> Generator[Session, None, None]:
    """FastAPI dependency that provides one database session per request.

    Usage in an endpoint:  db: Session = Depends(get_db)
    """
    db = SessionLocal()
    try:
        # Hand the session to the endpoint; execution pauses here
        # until the request is finished.
        yield db
    finally:
        # Always runs, even if the endpoint raised an error,
        # so connections are never left open.
        db.close()