"""Sample tenant website for the multi-tenant hosting platform.

One image serves every tenant. The tenant name, title and colour come from
environment variables set by the Helm chart, so user1/user2/user3 look
different while running the same code.

Endpoints
---------
/            HTML page (shows tenant, version and the pod that answered)
/api/info    Same info as JSON (used by the CI smoke test)
/healthz     Liveness probe  - "is the process alive?"
/ready       Readiness probe - "can this pod take traffic?"
/load        Burns CPU for ?ms=N milliseconds (used to trigger autoscaling)
/metrics     Prometheus metrics
"""

import math
import os
import socket
import time
from datetime import datetime, timezone

from flask import Flask, Response, g, jsonify, render_template_string, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)

TENANT = os.getenv("TENANT", "unknown")
SITE_TITLE = os.getenv("SITE_TITLE", f"{TENANT}'s website")
THEME_COLOR = os.getenv("THEME_COLOR", "#2563eb")
APP_VERSION = os.getenv("APP_VERSION", "dev")
POD_NAME = os.getenv("POD_NAME", socket.gethostname())
# When true, /ready returns 503. Used to demo an automatic rollback in CI/CD.
SIMULATE_FAILURE = os.getenv("SIMULATE_FAILURE", "false").lower() == "true"
MAX_LOAD_MS = int(os.getenv("MAX_LOAD_MS", "500"))

app = Flask(__name__)

# ---- Prometheus metrics -----------------------------------------------------
# Kubernetes namespace and pod labels are added by Prometheus at scrape time,
# so the tenant shows up as the "namespace" label in Grafana.
REQUESTS = Counter(
    "http_requests_total",
    "Total HTTP requests",
    ["method", "path", "status"],
)
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["method", "path"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5),
)
APP_INFO = Gauge("app_info", "Static app information", ["tenant", "version"])
APP_INFO.labels(tenant=TENANT, version=APP_VERSION).set(1)


@app.before_request
def _start_timer():
    g.start = time.perf_counter()


@app.after_request
def _record_metrics(response):
    # Use the route pattern (not the raw URL) to keep label cardinality low.
    path = request.url_rule.rule if request.url_rule else "unmatched"
    if path != "/metrics":
        elapsed = time.perf_counter() - g.get("start", time.perf_counter())
        LATENCY.labels(request.method, path).observe(elapsed)
        REQUESTS.labels(request.method, path, str(response.status_code)).inc()
    return response


def _info():
    return {
        "tenant": TENANT,
        "title": SITE_TITLE,
        "version": APP_VERSION,
        "pod": POD_NAME,
        "time": datetime.now(timezone.utc).isoformat(),
    }


PAGE = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{{ i.title }}</title>
  <style>
    body { margin:0; font-family: -apple-system, system-ui, sans-serif;
           background:#f8fafc; color:#0f172a; }
    header { background: {{ color }}; color:#fff; padding:48px 24px; }
    h1 { margin:0 0 8px; font-size:2rem; }
    main { max-width:720px; margin:32px auto; padding:0 24px; }
    table { border-collapse:collapse; width:100%; background:#fff; }
    td { border:1px solid #e2e8f0; padding:10px 14px; }
    td:first-child { font-weight:600; width:160px; background:#f1f5f9; }
    code { font-size:.95em; }
  </style>
</head>
<body>
  <header>
    <h1>{{ i.title }}</h1>
    <div>Hosted on the multi-tenant platform</div>
  </header>
  <main>
    <table>
      <tr><td>Tenant</td><td><code>{{ i.tenant }}</code></td></tr>
      <tr><td>Version</td><td><code>{{ i.version }}</code></td></tr>
      <tr><td>Served by pod</td><td><code>{{ i.pod }}</code></td></tr>
      <tr><td>Host</td><td><code>{{ host }}</code></td></tr>
      <tr><td>Time (UTC)</td><td><code>{{ i.time }}</code></td></tr>
    </table>
  </main>
</body>
</html>"""


@app.get("/")
def index():
    return render_template_string(PAGE, i=_info(), color=THEME_COLOR, host=request.host)


@app.get("/api/info")
def info():
    return jsonify(_info())


@app.get("/healthz")
def healthz():
    return jsonify(status="ok")


@app.get("/ready")
def ready():
    if SIMULATE_FAILURE:
        return jsonify(status="not-ready", reason="SIMULATE_FAILURE is set"), 503
    return jsonify(status="ready")


@app.get("/load")
def load():
    """Busy-loop for the requested milliseconds to generate CPU load."""
    try:
        ms = int(request.args.get("ms", "100"))
    except ValueError:
        return jsonify(error="ms must be an integer"), 400
    ms = max(0, min(ms, MAX_LOAD_MS))
    deadline = time.perf_counter() + ms / 1000
    x = 0.0
    while time.perf_counter() < deadline:
        x += math.sqrt(12345.6789) * math.sin(x)
    return jsonify(burned_ms=ms, pod=POD_NAME)


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)


if __name__ == "__main__":  # local development only; containers use gunicorn
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "8080")))
