#!/usr/bin/env bash
# Creates the whole local platform. Safe to run again (idempotent).
#
#   1. Docker network shared by the cluster and Kafka
#   2. k3d cluster (k3s: Traefik ingress, metrics-server, NetworkPolicy built in)
#   3. cert-manager + local certificate authority (automatic TLS)
#   4. Kafka (Docker) + event verifier + in-cluster "kafka" Service
#   5. Prometheus + Grafana (kube-prometheus-stack) + tenant dashboard
#
# Usage: scripts/setup-platform.sh [all|cluster|certs|kafka|monitoring]
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

STEP="${1:-all}"

check_prereqs() {
  info "Checking tools"
  need docker   "install Docker Desktop"
  need k3d      "brew install k3d"
  need kubectl  "brew install kubectl"
  need helm     "brew install helm"
  docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop first."
  local mem_gb
  mem_gb=$(( $(docker info --format '{{.MemTotal}}') / 1024 / 1024 / 1024 ))
  if [ "$mem_gb" -lt 5 ]; then
    warn "Docker has only ${mem_gb} GB of memory. Set 6 GB in Docker Desktop > Settings > Resources."
  else
    ok "Docker has ${mem_gb} GB of memory"
  fi
}

setup_cluster() {
  if ! docker network inspect "$DOCKER_NETWORK" >/dev/null 2>&1; then
    info "Creating Docker network $DOCKER_NETWORK ($DOCKER_SUBNET)"
    docker network create --subnet "$DOCKER_SUBNET" --ip-range "$DOCKER_IP_RANGE" "$DOCKER_NETWORK" >/dev/null
  fi
  if k3d cluster list "$CLUSTER_NAME" >/dev/null 2>&1; then
    ok "k3d cluster '$CLUSTER_NAME' already exists"
  else
    info "Creating k3d cluster '$CLUSTER_NAME'"
    k3d cluster create --config "$ROOT_DIR/platform/k3d-cluster.yaml"
  fi
  info "Waiting for node, Traefik and metrics-server"
  kc wait --for=condition=Ready nodes --all --timeout=180s
  # k3s installs Traefik with a one-off Helm job; wait for it to finish.
  for _ in $(seq 1 60); do
    kc -n kube-system get deploy traefik >/dev/null 2>&1 && break
    sleep 5
  done
  kc -n kube-system rollout status deploy/traefik --timeout=300s
  kc -n kube-system rollout status deploy/metrics-server --timeout=300s
  ok "Cluster ready (context: $KUBE_CONTEXT)"
}

setup_certs() {
  info "Installing cert-manager $CERT_MANAGER_VERSION"
  helm repo add jetstack https://charts.jetstack.io --force-update >/dev/null
  hm upgrade --install cert-manager jetstack/cert-manager \
    --namespace cert-manager --create-namespace \
    --version "$CERT_MANAGER_VERSION" \
    --set crds.enabled=true \
    --wait --timeout 5m
  info "Creating the platform certificate authority"
  kc apply -f "$ROOT_DIR/platform/cert-manager/cluster-issuers.yaml"
  kc -n cert-manager wait certificate/platform-ca --for=condition=Ready --timeout=120s
  kc wait clusterissuer/platform-ca --for=condition=Ready --timeout=60s
  export_ca
  ok "CA certificate saved to ${CA_FILE#"$ROOT_DIR"/}"
}

setup_kafka() {
  info "Starting Kafka (KRaft) and the event verifier"
  docker compose -f "$ROOT_DIR/kafka/docker-compose.yaml" up -d --build --wait
  docker exec "$KAFKA_CONTAINER" /opt/kafka/bin/kafka-topics.sh \
    --bootstrap-server localhost:9094 --create --if-not-exists \
    --topic "$KAFKA_TOPIC" --partitions 3 --replication-factor 1
  kc apply -f "$ROOT_DIR/platform/kafka/kafka-service.yaml"
  ok "Kafka ready: topic '$KAFKA_TOPIC', in-cluster address kafka.platform.svc.cluster.local:9092"
}

setup_monitoring() {
  info "Installing Prometheus + Grafana (kube-prometheus-stack $KUBE_PROMETHEUS_STACK_VERSION)"
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
  hm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
    --namespace monitoring --create-namespace \
    --version "$KUBE_PROMETHEUS_STACK_VERSION" \
    -f "$ROOT_DIR/platform/monitoring/values.yaml" \
    --wait --timeout 10m
  info "Loading the 'Tenant Websites' Grafana dashboard"
  kc -n monitoring create configmap tenant-websites-dashboard \
    --from-file="$ROOT_DIR/platform/monitoring/dashboards/tenant-websites.json" \
    --dry-run=client -o yaml \
    | kc label --local -f - grafana_dashboard=1 -o yaml \
    | kc apply -f -
  ok "Grafana: https://grafana.$BASE_DOMAIN  (admin / yotta-admin)"
}

check_prereqs
case "$STEP" in
  all)        setup_cluster; setup_certs; setup_kafka; setup_monitoring ;;
  cluster)    setup_cluster ;;
  certs)      setup_certs ;;
  kafka)      setup_kafka ;;
  monitoring) setup_monitoring ;;
  *) die "unknown step '$STEP' (use all|cluster|certs|kafka|monitoring)" ;;
esac

echo
ok "Platform setup done. Next: make hosts, then make tenants"
