import importlib
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def load_app(monkeypatch, **env):
    for key, value in env.items():
        monkeypatch.setenv(key, value)
    # prometheus_client keeps a global registry; reset it between reloads.
    from prometheus_client import REGISTRY

    for collector in list(REGISTRY._collector_to_names):  # noqa: SLF001
        if type(collector).__module__.startswith("prometheus_client.metrics"):
            REGISTRY.unregister(collector)
    sys.modules.pop("app", None)
    return importlib.import_module("app").app.test_client()


@pytest.fixture
def client(monkeypatch):
    return load_app(monkeypatch, TENANT="user1", APP_VERSION="sha-test", SIMULATE_FAILURE="false")


def test_index_shows_tenant(client):
    resp = client.get("/")
    assert resp.status_code == 200
    assert b"user1" in resp.data


def test_info_json(client):
    data = client.get("/api/info").get_json()
    assert data["tenant"] == "user1"
    assert data["version"] == "sha-test"


def test_probes_ok(client):
    assert client.get("/healthz").status_code == 200
    assert client.get("/ready").status_code == 200


def test_ready_fails_when_simulating_failure(monkeypatch):
    c = load_app(monkeypatch, TENANT="user1", SIMULATE_FAILURE="true")
    assert c.get("/ready").status_code == 503
    assert c.get("/healthz").status_code == 200  # liveness stays green


def test_load_is_capped(client):
    data = client.get("/load?ms=99999").get_json()
    assert data["burned_ms"] == 500
    assert client.get("/load?ms=abc").status_code == 400


def test_metrics_exposed(client):
    client.get("/")
    body = client.get("/metrics").data.decode()
    assert "http_requests_total" in body
    assert 'app_info{tenant="user1",version="sha-test"} 1.0' in body


def test_build_event_shape():
    from consumer import validate
    from events import build_event

    event = build_event("WebsiteCreated", "user2", "sha-abc", {"hosts": ["user2.example.com"]})
    assert event["type"] == "WebsiteCreated"
    assert validate(event) == []
    assert validate({"type": "x"}) != []
