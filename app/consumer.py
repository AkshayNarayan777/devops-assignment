"""Event verifier: consumes platform events from Kafka and checks their shape.

Runs as the `event-verifier` container in kafka/docker-compose.yaml.
Watch it with:  docker logs -f event-verifier
"""

import json
import logging
import os
import sys
import time

from kafka import KafkaConsumer
from kafka.errors import KafkaError

REQUIRED_FIELDS = ("id", "type", "source", "time", "tenant", "version")

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s", stream=sys.stdout)
log = logging.getLogger("verifier")


def validate(event):
    """Return a list of problems; empty list means the event is valid."""
    if not isinstance(event, dict):
        return ["event is not a JSON object"]
    return [f"missing field '{f}'" for f in REQUIRED_FIELDS if not event.get(f)]


def connect(bootstrap, topic, group):
    while True:
        try:
            return KafkaConsumer(
                topic,
                bootstrap_servers=bootstrap,
                group_id=group,
                auto_offset_reset="earliest",
                enable_auto_commit=True,
                value_deserializer=lambda b: json.loads(b.decode("utf-8")),
                key_deserializer=lambda b: b.decode("utf-8") if b else None,
            )
        except KafkaError as exc:
            log.info("Kafka not reachable at %s yet (%s), retrying in 3s...", bootstrap, exc)
            time.sleep(3)


def main():
    bootstrap = os.getenv("KAFKA_BOOTSTRAP", "kafka:19092")
    topic = os.getenv("KAFKA_TOPIC", "website-events")
    group = os.getenv("CONSUMER_GROUP", "event-verifier")
    consumer = connect(bootstrap, topic, group)
    log.info("Listening on topic '%s' (group '%s')", topic, group)
    for msg in consumer:
        event = msg.value
        problems = validate(event)
        if problems:
            log.info("INVALID  offset=%s key=%s problems=%s raw=%s",
                     msg.offset, msg.key, problems, event)
            continue
        log.info("OK  %-22s tenant=%-6s version=%-12s offset=%s id=%s",
                 event["type"], event["tenant"], event["version"], msg.offset, event["id"])


if __name__ == "__main__":
    main()
