import pytest
from pydantic import ValidationError

from app.core.config import Settings


def make(**values) -> Settings:
    # _env_file=None: ignore the real .env file, use only the values given here
    return Settings(_env_file=None, **values)


def test_builds_url_from_separate_parts(monkeypatch):
    monkeypatch.delenv("DATABASE_URL", raising=False)
    settings = make(postgres_user="u", postgres_password="p", postgres_db="d")
    assert settings.database_url == "postgresql+psycopg://u:p@localhost:5432/d"


def test_hosting_url_gets_the_driver_name(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "postgresql://u:p@host.example/db?sslmode=require")
    settings = make()
    assert settings.database_url == "postgresql+psycopg://u:p@host.example/db?sslmode=require"


def test_old_postgres_scheme_also_works(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", "postgres://u:p@host/db")
    assert make().database_url == "postgresql+psycopg://u:p@host/db"


def test_missing_database_settings_fail_at_startup(monkeypatch):
    monkeypatch.delenv("DATABASE_URL", raising=False)
    for name in ("POSTGRES_USER", "POSTGRES_PASSWORD", "POSTGRES_DB"):
        monkeypatch.delenv(name, raising=False)
    with pytest.raises(ValidationError):
        make()
