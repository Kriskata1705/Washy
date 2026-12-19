# Image for hosting the Washy API (e.g. on Render). Local development still
# uses the virtualenv + docker-compose (database only), not this file.
FROM python:3.14-slim

WORKDIR /app
ENV PYTHONUNBUFFERED=1

# Install the packages first: this layer is cached until requirements.txt changes
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY alembic.ini .
COPY alembic ./alembic
COPY app ./app

# 1) create/update the database tables, 2) start the server.
# Hosting platforms tell us the port in $PORT (8000 when it is not set).
CMD ["sh", "-c", "alembic upgrade head && uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
