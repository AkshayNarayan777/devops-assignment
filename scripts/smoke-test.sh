#!/usr/bin/env bash
# Checks a tenant website end to end, through the ingress, over verified TLS:
#   certificate issued -> HTTPS reachable -> right tenant -> right version
#
# Usage: scripts/smoke-test.sh <tenant> [expected-version]
#   HOST defaults to <tenant>.<BASE_DOMAIN>
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"
require_tenant_arg "$TENANT"
EXPECTED_VERSION="${2:-}"
HOST="${HOST:-${TENANT}.${BASE_DOMAIN}}"

ensure_ca

info "Waiting for TLS certificate ${TENANT}-tls"
kc -n "$TENANT" wait "certificate/${TENANT}-tls" --for=condition=Ready --timeout=120s >/dev/null

# --resolve sends the request to the local ingress without needing DNS or
# /etc/hosts; --cacert makes curl verify the certificate properly.
BODY=""
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if BODY="$(curl -fsS --max-time 5 --resolve "${HOST}:443:127.0.0.1" --cacert "$CA_FILE" "https://${HOST}/api/info")"; then
    break
  fi
  warn "attempt $attempt failed, retrying in 3s"
  BODY=""
  sleep 3
done
[ -n "$BODY" ] || die "https://${HOST} did not respond"
echo "$BODY"

echo "$BODY" | grep -Eq "\"tenant\": ?\"${TENANT}\"" || die "response is not from tenant '$TENANT'"
if [ -n "$EXPECTED_VERSION" ]; then
  echo "$BODY" | grep -Eq "\"version\": ?\"${EXPECTED_VERSION}\"" \
    || die "expected version '$EXPECTED_VERSION' is not live"
fi
ok "https://${HOST} is healthy${EXPECTED_VERSION:+ and serving $EXPECTED_VERSION}"
