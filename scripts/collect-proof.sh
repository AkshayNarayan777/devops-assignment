#!/usr/bin/env bash
# Saves the "proof of work" command outputs into docs/proof/ so they can be
# committed with the repo next to the screenshots.
#
# Usage: scripts/collect-proof.sh [tenant ...]     (default: user1 user2 user3)
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANTS="${*:-user1 user2 user3}"
mkdir -p "$PROOF_DIR"
ensure_ca

# Runs a command, printing it like a terminal session, into a file.
run() {
  local out="$1"; shift
  {
    echo "\$ $*"
    "$@" 2>&1 || true
    echo
  } >> "$out"
}

# ---- 1. Cluster ---------------------------------------------------------------
F="$PROOF_DIR/01-cluster.txt"; : > "$F"
run "$F" kubectl --context "$KUBE_CONTEXT" get nodes -o wide
run "$F" kubectl --context "$KUBE_CONTEXT" get namespaces -L platform.yotta/tenant,pod-security.kubernetes.io/enforce
run "$F" kubectl --context "$KUBE_CONTEXT" get clusterissuer
run "$F" helm --kube-context "$KUBE_CONTEXT" list -A
ok "${F#"$ROOT_DIR"/}"

# ---- 2. Each tenant -------------------------------------------------------------
for T in $TENANTS; do
  F="$PROOF_DIR/02-tenant-${T}.txt"; : > "$F"
  run "$F" kubectl --context "$KUBE_CONTEXT" get all -n "$T"
  run "$F" kubectl --context "$KUBE_CONTEXT" get ingress,certificate -n "$T"
  run "$F" kubectl --context "$KUBE_CONTEXT" get hpa,pdb -n "$T"
  run "$F" kubectl --context "$KUBE_CONTEXT" get networkpolicy -n "$T"
  run "$F" kubectl --context "$KUBE_CONTEXT" describe resourcequota -n "$T"
  run "$F" kubectl --context "$KUBE_CONTEXT" get limitrange -n "$T" -o wide
  run "$F" helm --kube-context "$KUBE_CONTEXT" history "$T" -n "$T"
  ok "${F#"$ROOT_DIR"/}"
done

# ---- 3. Access over HTTPS -------------------------------------------------------
F="$PROOF_DIR/03-access-curl.txt"; : > "$F"
for T in $TENANTS; do
  H="${T}.${BASE_DOMAIN}"
  run "$F" curl -sS --resolve "${H}:443:127.0.0.1" --cacert "$CA_FILE" \
    -w '\nHTTP %{http_code}  TLS-verify=%{ssl_verify_result} (0 = valid)\n' "https://${H}/api/info"
  run "$F" curl -sS -o /dev/null --resolve "${H}:80:127.0.0.1" \
    -w 'http://%{url_effective} -> HTTP %{http_code} redirect to %{redirect_url}\n' "http://${H}/"
done
ok "${F#"$ROOT_DIR"/}"

# ---- 4. Network isolation test --------------------------------------------------
# A pod in a neutral namespace tries to reach user2 directly (must be blocked
# by NetworkPolicy), then through the ingress controller (must work).
F="$PROOF_DIR/04-network-isolation.txt"; : > "$F"
kc create namespace netpol-test --dry-run=client -o yaml | kc apply -f - >/dev/null
{
  echo "# From namespace netpol-test, call user2's Service directly (expected: timeout = BLOCKED)"
  kc -n netpol-test run np-direct --image=curlimages/curl:8.11.1 --restart=Never --rm -i --quiet \
    --command -- sh -c 'curl -sS -m 5 http://user2.user2.svc.cluster.local/healthz && echo "REACHABLE (unexpected)" || echo "BLOCKED by NetworkPolicy (expected)"' 2>&1 || true
  echo
  echo "# Same pod, through the ingress controller (expected: 200 = ALLOWED)"
  kc -n netpol-test run np-ingress --image=curlimages/curl:8.11.1 --restart=Never --rm -i --quiet \
    --command -- sh -c 'curl -sk -m 5 -o /dev/null -w "HTTP %{http_code}\n" -H "Host: user2.example.com" https://traefik.kube-system.svc.cluster.local/healthz' 2>&1 || true
} >> "$F"
kc delete namespace netpol-test --wait=false >/dev/null 2>&1 || true
ok "${F#"$ROOT_DIR"/}"

# ---- 5. Scaling -----------------------------------------------------------------
F="$PROOF_DIR/05-scaling.txt"; : > "$F"
run "$F" kubectl --context "$KUBE_CONTEXT" get hpa -A
run "$F" kubectl --context "$KUBE_CONTEXT" top pods -A -l app.kubernetes.io/component=web
for T in $TENANTS; do
  run "$F" kubectl --context "$KUBE_CONTEXT" describe hpa "$T" -n "$T"
done
ok "${F#"$ROOT_DIR"/}"

# ---- 6. Kafka events ------------------------------------------------------------
F="$PROOF_DIR/06-kafka-events.txt"; : > "$F"
{
  echo "\$ scripts/kafka-consume.sh"
  bash "$ROOT_DIR/scripts/kafka-consume.sh" 2>&1
  echo
  echo "\$ docker logs event-verifier --tail 50"
  docker logs event-verifier --tail 50 2>&1
} >> "$F" || true
ok "${F#"$ROOT_DIR"/}"

echo
ok "Proof saved in ${PROOF_DIR#"$ROOT_DIR"/}/ - add your screenshots there too."
