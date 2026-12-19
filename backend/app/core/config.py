from pathlib import Path
from pydantic import Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

ROOT_DIR = Path(__file__).resolve().parents[3]

# Project root (Washy/): config.py -> core -> app -> backend -> Washy
# The .env file with secrets lives there.
class Settings(BaseSettings):
    """Application settings, loaded automatically from the .env file.

    Each field maps to an environment variable with the same name
    (case-insensitive), e.g. POSTGRES_USER -> postgres_user.
    If a required field is missing, the app fails at startup with a clear error.
    """

    # Read values from .env and ignore any variables we don't define here
    model_config = SettingsConfigDict(env_file = ROOT_DIR / ".env", extra='ignore')

    # Option 1 (local Docker): three separate values in .env.
    # They are optional here only because option 2 can replace them;
    # the check below makes sure at least one of the two options is complete.
    postgres_user: str | None = None
    postgres_password: str | None = None
    postgres_db: str | None = None

    # Optional: defaults work for local development with Docker
    postgres_host: str = 'localhost'
    postgres_port: int = 5432

    # Option 2 (hosting, e.g. Neon + Render): ONE full address in the
    # DATABASE_URL environment variable, e.g. postgresql://user:pass@host/db?sslmode=require
    # It contains the password, so it is set in the hosting dashboard, never in git.
    database_url_env: str | None = Field(default=None, validation_alias="DATABASE_URL")

    @model_validator(mode="after")
    def check_database_is_configured(self):
        has_parts = all([self.postgres_user, self.postgres_password, self.postgres_db])
        if not self.database_url_env and not has_parts:
            raise ValueError(
                "Set DATABASE_URL, or POSTGRES_USER, POSTGRES_PASSWORD and POSTGRES_DB"
            )
        return self

    @property
    def database_url(self) -> str:
        """Build the SQLAlchemy connection URL.
        Format: postgresql+psycopg://user:password@host:port/database
        'psycopg' is the driver SQLAlchemy uses to talk to PostgreSQL.
        """
        if self.database_url_env:
            url = self.database_url_env
            # Hosting providers give "postgresql://..." (or the old "postgres://...");
            # SQLAlchemy needs the driver name in it: "postgresql+psycopg://..."
            for prefix in ("postgresql://", "postgres://"):
                if url.startswith(prefix):
                    return "postgresql+psycopg://" + url[len(prefix):]
            return url
        return(
            f"postgresql+psycopg://{self.postgres_user}:{self.postgres_password}"
            f"@{self.postgres_host}:{self.postgres_port}/{self.postgres_db}"
        )

settings = Settings()