#!/usr/bin/env bash
# Deletes everything the setup created: the k3d cluster, Kafka and the network.
#
# Usage: scripts/teardown.sh [-y]
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

if [ "${1:-}" != "-y" ]; then
  printf 'This deletes the k3d cluster "%s", Kafka and its data. Continue? [y/N] ' "$CLUSTER_NAME"
  read -r answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || { echo "Cancelled."; exit 0; }
fi

info "Stopping Kafka"
docker compose -f "$ROOT_DIR/kafka/docker-compose.yaml" down || true
info "Deleting k3d cluster $CLUSTER_NAME"
k3d cluster delete "$CLUSTER_NAME" || true
info "Removing Docker network $DOCKER_NETWORK"
docker network rm "$DOCKER_NETWORK" >/dev/null 2>&1 || true
ok "Teardown complete"
