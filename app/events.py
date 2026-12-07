"""Publish platform events (e.g. WebsiteCreated) to Kafka.

Used two ways:
  * by the Helm post-install / post-upgrade hook Job, so the platform emits
    WebsiteCreated / WebsiteUpdated once per successful deployment;
  * as a library (build_event) by the tests.

CLI:
  python events.py --type WebsiteCreated

Configuration comes from environment variables:
  KAFKA_BOOTSTRAP        e.g. kafka.platform.svc.cluster.local:9092
  KAFKA_TOPIC            default: website-events
  TENANT, APP_VERSION    describe the website
  SITE_HOSTS             comma-separated list of domains
  EVENTS_FAIL_ON_ERROR   "true" -> exit 1 if Kafka is unreachable
"""

import argparse
import json
import logging
import os
import sys
import uuid
from datetime import datetime, timezone

log = logging.getLogger("events")

EVENT_SOURCE = "platform/tenant-site"


def build_event(event_type, tenant, version, data=None):
    """Return an event dict. Shape is shared with scripts/publish-event.sh."""
    return {
        "id": str(uuid.uuid4()),
        "type": event_type,
        "source": EVENT_SOURCE,
        "time": datetime.now(timezone.utc).isoformat(),
        "tenant": tenant,
        "version": version,
        "data": data or {},
    }


def publish(event, bootstrap, topic, timeout=15):
    """Send one event and wait for the broker to acknowledge it."""
    from kafka import KafkaProducer  # imported lazily so tests don't need Kafka

    producer = KafkaProducer(
        bootstrap_servers=bootstrap,
        acks="all",
        retries=5,
        request_timeout_ms=timeout * 1000,
        max_block_ms=timeout * 1000,
        key_serializer=lambda k: k.encode("utf-8"),
        value_serializer=lambda v: json.dumps(v).encode("utf-8"),
    )
    try:
        meta = producer.send(topic, key=event["tenant"], value=event).get(timeout=timeout)
        return meta.partition, meta.offset
    finally:
        producer.flush(timeout=timeout)
        producer.close(timeout=timeout)


def main(argv=None):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--type", required=True, help="Event type, e.g. WebsiteCreated")
    args = parser.parse_args(argv)

    bootstrap = os.getenv("KAFKA_BOOTSTRAP", "kafka.platform.svc.cluster.local:9092")
    topic = os.getenv("KAFKA_TOPIC", "website-events")
    fail_on_error = os.getenv("EVENTS_FAIL_ON_ERROR", "false").lower() == "true"
    hosts = [h for h in os.getenv("SITE_HOSTS", "").split(",") if h]

    event = build_event(
        args.type,
        tenant=os.getenv("TENANT", "unknown"),
        version=os.getenv("APP_VERSION", "dev"),
        data={
            "namespace": os.getenv("POD_NAMESPACE", ""),
            "release_revision": os.getenv("RELEASE_REVISION", ""),
            "hosts": hosts,
        },
    )
    try:
        partition, offset = publish(event, bootstrap, topic)
        log.info("published %s to %s (partition=%s offset=%s): %s",
                 args.type, topic, partition, offset, json.dumps(event))
        return 0
    except Exception as exc:  # noqa: BLE001 - we want to log any failure
        log.error("could not publish %s to %s at %s: %s", args.type, topic, bootstrap, exc)
        # By default a Kafka outage must not fail (and roll back) a deployment.
        return 1 if fail_on_error else 0


if __name__ == "__main__":
    sys.exit(main())
