#!/usr/bin/env bash
# Platform-team step: create a tenant's namespace and its guardrails.
#   - namespace with Pod Security "restricted" enforced
#   - ResourceQuota + LimitRange + default-deny NetworkPolicy (tenant-baseline chart)
# The tenant's CI/CD pipeline can deploy its website only after this.
#
# Usage: scripts/onboard-tenant.sh <tenant>
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"
require_tenant_arg "$TENANT"

info "Onboarding tenant '$TENANT'"
cat <<EOF | kc apply -f -
apiVersion: v1
kind: Namespace
metadata:
  name: ${TENANT}
  labels:
    platform.yotta/tenant: "${TENANT}"
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/audit: restricted
    pod-security.kubernetes.io/warn: restricted
EOF

hm upgrade --install "${TENANT}-baseline" "$ROOT_DIR/helm/tenant-baseline" \
  --namespace "$TENANT" --wait --timeout 2m

ok "Namespace '$TENANT' ready with quota, limits and default-deny network policy"
kc -n "$TENANT" get resourcequota,limitrange,networkpolicy
