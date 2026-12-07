#!/usr/bin/env bash
# Removes a custom domain added with add-domain.sh. No redeploy needed.
#
# Usage: scripts/remove-domain.sh <tenant> <domain>
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"; DOMAIN="$(printf '%s' "${2:-}" | tr '[:upper:]' '[:lower:]')"
require_tenant_arg "$TENANT"
[ -n "$DOMAIN" ] || die "missing domain"

NAME="domain-$(printf '%s' "$DOMAIN" | tr '.' '-' | cut -c1-50 | sed 's/-*$//')"
kc -n "$TENANT" get ingress "$NAME" >/dev/null 2>&1 || die "'$DOMAIN' is not a custom domain of '$TENANT'"

kc -n "$TENANT" delete ingress "$NAME"
kc -n "$TENANT" delete secret "${NAME}-tls" --ignore-not-found
ok "Removed $DOMAIN from $TENANT"
