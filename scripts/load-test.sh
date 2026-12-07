#!/usr/bin/env bash
# Sends heavy CPU load to one tenant website and records how the HPA reacts.
#
# Output (in docs/proof/):
#   hpa-watch-<tenant>-<time>.log   HPA + pods every 10s, during and after the load
#   load-<tenant>-<time>.txt        load generator summary
#
# Usage: scripts/load-test.sh <tenant> [duration] [concurrency] [cpu-ms-per-request]
#   e.g. scripts/load-test.sh user1 180s 20 150
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"
require_tenant_arg "$TENANT"
DURATION="${2:-180s}"
CONCURRENCY="${3:-20}"
CPU_MS="${4:-150}"
COOLDOWN_SECONDS="${COOLDOWN_SECONDS:-150}"
HOST="${HOST:-${TENANT}.${BASE_DOMAIN}}"

need hey "brew install hey"
ensure_ca

curl -fsS --max-time 5 --cacert "$CA_FILE" "https://${HOST}/healthz" >/dev/null 2>&1 \
  || die "cannot reach https://${HOST}. Add it to /etc/hosts first: make hosts"

mkdir -p "$PROOF_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
WATCH_LOG="$PROOF_DIR/hpa-watch-${TENANT}-${STAMP}.log"
LOAD_LOG="$PROOF_DIR/load-${TENANT}-${STAMP}.txt"

watch_hpa() {
  set +e  # a failed kubectl call must not stop the watcher
  while true; do
    {
      echo "===== $(date '+%H:%M:%S') ====="
      kc -n "$TENANT" get hpa "$TENANT" --no-headers 2>/dev/null
      kc -n "$TENANT" get pods -l app.kubernetes.io/component=web --no-headers 2>/dev/null \
        | awk '{printf "  %-40s %-8s %s\n", $1, $2, $3}'
      kc -n "$TENANT" top pods -l app.kubernetes.io/component=web --no-headers 2>/dev/null \
        | awk '{printf "  top %-36s cpu=%-6s mem=%s\n", $1, $2, $3}'
    } >> "$WATCH_LOG"
    sleep 10
  done
}

info "Before load:"
kc -n "$TENANT" get hpa "$TENANT"

watch_hpa &
WATCH_PID=$!
trap 'kill $WATCH_PID 2>/dev/null || true' EXIT

info "Sending load: $CONCURRENCY parallel users for $DURATION, ${CPU_MS}ms CPU per request"
info "Watch live in another terminal:  kubectl -n $TENANT get hpa,pods -w"
hey -z "$DURATION" -c "$CONCURRENCY" "https://${HOST}/load?ms=${CPU_MS}" | tee "$LOAD_LOG"

info "Load finished. Peak state:"
kc -n "$TENANT" get hpa "$TENANT"
kc -n "$TENANT" describe hpa "$TENANT" | sed -n '/Events:/,$p' | tee -a "$LOAD_LOG"

info "Cooling down for ${COOLDOWN_SECONDS}s to record the scale-down"
sleep "$COOLDOWN_SECONDS"
kc -n "$TENANT" get hpa "$TENANT"

ok "Saved ${WATCH_LOG#"$ROOT_DIR"/} and ${LOAD_LOG#"$ROOT_DIR"/}"
