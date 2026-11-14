from sqlalchemy.orm import DeclarativeBase


class Base(DeclarativeBase):
    """Parent class for all database models (tables).

    Every model inherits from Base, e.g. `class User(Base): ...`.
    Base.metadata collects the description of all tables, which Alembic
    compares with the real database to generate migrations automatically.
    """