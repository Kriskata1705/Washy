import os

# pytest loads conftest.py before any test file, so this runs before the app
# is imported. app/core/config.py needs the database settings at import time
# and would fail without a .env file (e.g. on a fresh clone or in CI).
# setdefault only fills in values that are missing, so a real .env or real
# environment variables still win. The tests never connect to this database:
# they replace every database call with a fake.
os.environ.setdefault("POSTGRES_USER", "test")
os.environ.setdefault("POSTGRES_PASSWORD", "test")
os.environ.setdefault("POSTGRES_DB", "washy_test")
