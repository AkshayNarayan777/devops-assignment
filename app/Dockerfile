# syntax=docker/dockerfile:1

# ---------- Stage 1: install dependencies ----------
FROM python:3.12-slim AS builder
WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# ---------- Stage 2: small runtime image ----------
FROM python:3.12-slim

ARG APP_VERSION=dev
LABEL org.opencontainers.image.title="tenant-site" \
      org.opencontainers.image.description="Sample tenant website for the multi-tenant hosting platform" \
      org.opencontainers.image.version="${APP_VERSION}"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=${APP_VERSION} \
    PORT=8080

# Run as a fixed, non-root user (matches runAsUser in the Helm chart).
RUN groupadd --gid 10001 app && useradd --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=builder /install /usr/local
WORKDIR /app
COPY --chown=10001:10001 app.py events.py consumer.py gunicorn.conf.py ./

USER 10001
EXPOSE 8080

CMD ["gunicorn", "-c", "gunicorn.conf.py", "app:app"]
