from pathlib import Path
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

    # Required: no default value, must be present in .env
    postgres_user: str
    postgres_password: str
    postgres_db: str

    # Optional: defaults work for local development with Docker
    postgres_host: str = 'localhost'
    postgres_port: int = 5432

    @property
    def database_url(self) -> str:
        """Build the SQLAlchemy connection URL.
        Format: postgresql+psycopg://user:password@host:port/database
        'psycopg' is the driver SQLAlchemy uses to talk to PostgreSQL.
        """
        return(
            f"postgresql+psycopg://{self.postgres_user}:{self.postgres_password}"
            f"@{self.postgres_host}:{self.postgres_port}/{self.postgres_db}"
        )

settings = Settings()