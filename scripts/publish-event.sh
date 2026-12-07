#!/usr/bin/env bash
# Publishes one platform event to Kafka from the host (used by CI/CD).
# Same JSON shape as app/events.py, so the event verifier accepts both.
#
# Usage: scripts/publish-event.sh <type> <tenant> <version> [message]
#   e.g. scripts/publish-event.sh DeploymentSucceeded user1 sha-1a2b3c4 "deployed by CI"
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TYPE="${1:-}"; TENANT="${2:-}"; VERSION="${3:-}"; MESSAGE="${4:-}"
[ -n "$TYPE" ] && [ -n "$TENANT" ] && [ -n "$VERSION" ] \
  || die "usage: publish-event.sh <type> <tenant> <version> [message]"

# Keep values JSON-safe: drop quotes, backslashes, '|' (our key separator) and newlines.
clean() { printf '%s' "$1" | tr -d '"\\|' | tr '\n\r' '  '; }

RUN_URL=""
if [ -n "${GITHUB_RUN_ID:-}" ]; then
  RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID}"
fi

EVENT=$(printf '{"id":"%s","type":"%s","source":"%s","time":"%s","tenant":"%s","version":"%s","data":{"message":"%s","git_ref":"%s","git_sha":"%s","actor":"%s","run_url":"%s"}}' \
  "$(new_uuid)" "$(clean "$TYPE")" "ci/github-actions" "$(timestamp)" \
  "$(clean "$TENANT")" "$(clean "$VERSION")" "$(clean "$MESSAGE")" \
  "$(clean "${GITHUB_REF_NAME:-local}")" "$(clean "${GITHUB_SHA:-}")" \
  "$(clean "${GITHUB_ACTOR:-$(whoami)}")" "$RUN_URL")

docker inspect "$KAFKA_CONTAINER" >/dev/null 2>&1 || die "Kafka container '$KAFKA_CONTAINER' is not running"

# Message key = tenant, so all events of one tenant land in the same
# partition and stay in order.
printf '%s|%s\n' "$TENANT" "$EVENT" | docker exec -i "$KAFKA_CONTAINER" \
  /opt/kafka/bin/kafka-console-producer.sh \
  --bootstrap-server localhost:9094 \
  --topic "$KAFKA_TOPIC" \
  --producer-property acks=all \
  --property parse.key=true \
  --property key.separator='|'

ok "Published $TYPE for $TENANT ($VERSION) to topic $KAFKA_TOPIC"
echo "$EVENT"
