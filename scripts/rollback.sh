#!/usr/bin/env bash
# Manually rolls a tenant website back with Helm.
#
# Usage: scripts/rollback.sh <tenant> [revision]
#   without a revision, goes back to the previous one
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"
require_tenant_arg "$TENANT"
REVISION="${2:-}"

info "Release history before rollback"
hm history "$TENANT" -n "$TENANT" --max 10

info "Rolling back $TENANT${REVISION:+ to revision $REVISION}"
# shellcheck disable=SC2086 # REVISION is intentionally optional
hm rollback "$TENANT" $REVISION -n "$TENANT" --wait --timeout 3m

ok "Rolled back"
hm history "$TENANT" -n "$TENANT" --max 5
