FROM python:3.12-slim

ENV POETRY_VIRTUALENVS_CREATE=false PYTHONUNBUFFERED=1

RUN pip install --no-cache-dir poetry

WORKDIR /app/

COPY pyproject.toml poetry.lock ./

RUN poetry install --only main --no-root

COPY . ./reporting

ENTRYPOINT ["python", "-m", "reporting.run_weekly"]
