#!/usr/bin/env bash
# Maps a custom domain to a tenant website ON THE FLY.
#
# How it works: it creates one small Ingress object in the tenant namespace.
#   - Traefik watches Ingress objects and starts routing the new host within
#     seconds - no restart, no redeploy, no cluster change.
#   - cert-manager sees the annotation and issues a TLS certificate for it.
# Safety: a domain already used by ANOTHER tenant is refused (stops one
# tenant hijacking another tenant's traffic).
#
# Usage: scripts/add-domain.sh <tenant> <domain>
#   e.g. scripts/add-domain.sh user1 shop.user1.example.com
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"; DOMAIN="$(printf '%s' "${2:-}" | tr '[:upper:]' '[:lower:]')"
require_tenant_arg "$TENANT"
[[ "$DOMAIN" =~ ^([a-z0-9]([-a-z0-9]*[a-z0-9])?\.)+[a-z]{2,}$ ]] || die "invalid domain '$DOMAIN'"

kc -n "$TENANT" get service "$TENANT" >/dev/null 2>&1 \
  || die "tenant '$TENANT' has no website deployed yet"

# Is the domain already mapped somewhere?
OWNER="$(kc get ingress -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{range .spec.rules[*]}{.host}{" "}{end}{"\n"}{end}' \
  | awk -v d="$DOMAIN" '{for (i=2; i<=NF; i++) if ($i == d) print $1}' | head -n1)"
if [ -n "$OWNER" ] && [ "$OWNER" != "$TENANT" ]; then
  die "domain '$DOMAIN' already belongs to tenant '$OWNER'"
fi
if [ "$OWNER" = "$TENANT" ]; then
  ok "domain '$DOMAIN' is already mapped to '$TENANT'"; exit 0
fi

NAME="domain-$(printf '%s' "$DOMAIN" | tr '.' '-' | cut -c1-50 | sed 's/-*$//')"
MIDDLEWARE_ANNOTATION=""
if kc -n "$TENANT" get middlewares.traefik.io redirect-https >/dev/null 2>&1; then
  MIDDLEWARE_ANNOTATION="traefik.ingress.kubernetes.io/router.middlewares: ${TENANT}-redirect-https@kubernetescrd"
fi

info "Mapping https://$DOMAIN -> tenant $TENANT"
cat <<EOF | kc apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ${NAME}
  namespace: ${TENANT}
  labels:
    platform.yotta/custom-domain: "true"
    platform.yotta/tenant: "${TENANT}"
  annotations:
    cert-manager.io/cluster-issuer: platform-ca
    ${MIDDLEWARE_ANNOTATION}
spec:
  ingressClassName: traefik
  tls:
    - hosts: ["${DOMAIN}"]
      secretName: ${NAME}-tls
  rules:
    - host: ${DOMAIN}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ${TENANT}
                port:
                  name: http
EOF

info "Waiting for the TLS certificate"
kc -n "$TENANT" wait "certificate/${NAME}-tls" --for=condition=Ready --timeout=120s

ensure_ca
info "Testing https://$DOMAIN (through the ingress, TLS verified)"
# Traefik loads the new certificate a few seconds after cert-manager marks it
# Ready; until then it serves its default certificate, so retry briefly.
BODY=""
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if BODY="$(curl -fsS --max-time 5 --resolve "${DOMAIN}:443:127.0.0.1" --cacert "$CA_FILE" "https://${DOMAIN}/api/info" 2>/dev/null)"; then
    break
  fi
  BODY=""
  info "certificate not loaded by Traefik yet (attempt $attempt), retrying in 3s"
  sleep 3
done
[ -n "$BODY" ] || die "https://${DOMAIN} did not pass the TLS check. Try: curl -v --resolve ${DOMAIN}:443:127.0.0.1 --cacert ${CA_FILE#"$ROOT_DIR"/} https://${DOMAIN}/api/info"
echo "$BODY"
ok "Domain live. For a browser, add to /etc/hosts:  127.0.0.1 ${DOMAIN}"
