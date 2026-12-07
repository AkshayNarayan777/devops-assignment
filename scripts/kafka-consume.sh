#!/usr/bin/env bash
# Shows events on the website-events topic.
#
# Usage: scripts/kafka-consume.sh            # print all events, exit after 10s idle
#        scripts/kafka-consume.sh --follow   # keep listening (Ctrl+C to stop)
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

EXTRA="--timeout-ms 10000"
[ "${1:-}" = "--follow" ] && EXTRA=""

info "Events on topic '$KAFKA_TOPIC' (key = tenant)"
# shellcheck disable=SC2086 # EXTRA is intentionally word-split
docker exec "$KAFKA_CONTAINER" /opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9094 \
  --topic "$KAFKA_TOPIC" \
  --from-beginning \
  --property print.key=true \
  --property print.partition=true \
  --property print.offset=true \
  --property key.separator=' | ' \
  $EXTRA || true
