# Build from the repository root: the image also contains web/.
FROM python:3.12-slim AS base
WORKDIR /app/backend
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
COPY backend/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
RUN useradd --no-create-home app

FROM base AS test
COPY backend/requirements-dev.txt .
RUN pip install --no-cache-dir -r requirements-dev.txt
COPY backend .
COPY web /app/web
COPY README.md /app/
USER app
CMD ["python", "-m", "pytest", "-q", "-p", "no:cacheprovider", "tests"]

FROM base AS runtime
COPY backend/*.py backend/seed_projects.sample.json ./
COPY backend/db ./db
COPY backend/tools ./tools
COPY web /app/web
USER app
CMD ["uvicorn", "--factory", "main:create_app", "--host", "0.0.0.0", "--port", "8000"]
