#!/usr/bin/env bash
# Deploys (or upgrades) one tenant website with Helm.
# Used both by hand (make deploy) and by the CI/CD pipeline.
#
# If the new version does not become healthy within the timeout, Helm
# automatically rolls back to the last working revision
# (--rollback-on-failure in Helm 4, --atomic in Helm 3).
#
# Usage: scripts/deploy-tenant.sh <tenant> [image-tag] [extra helm args...]
#   image-tag defaults to $IMAGE_TAG, then to .local-image-tag
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

TENANT="${1:-}"
require_tenant_arg "$TENANT"
shift

TAG="${1:-${IMAGE_TAG:-}}"
[ $# -gt 0 ] && shift
if [ -z "$TAG" ] && [ -s "$ROOT_DIR/.local-image-tag" ]; then
  TAG="$(cat "$ROOT_DIR/.local-image-tag")"
fi
[ -n "$TAG" ] || die "no image tag given. Run scripts/build-local-image.sh or pass a tag."

VALUES="$ROOT_DIR/tenants/${TENANT}.yaml"
[ -f "$VALUES" ] || die "tenant values file not found: tenants/${TENANT}.yaml"

# Separation of duties: the namespace and its quota are created by the
# platform team (onboard-tenant.sh), not by the deploy pipeline.
LABEL="$(kc get namespace "$TENANT" -o jsonpath='{.metadata.labels.platform\.yotta/tenant}' 2>/dev/null || true)"
[ "$LABEL" = "$TENANT" ] || die "namespace '$TENANT' is not onboarded. Run: scripts/onboard-tenant.sh $TENANT"

FLAG="$(rollback_on_failure_flag)"
TIMEOUT="${HELM_TIMEOUT:-3m}"

info "Deploying $TENANT with image tag $TAG (helm $FLAG --wait --timeout $TIMEOUT)"
hm upgrade --install "$TENANT" "$ROOT_DIR/helm/tenant-site" \
  --namespace "$TENANT" \
  -f "$VALUES" \
  --set image.repository="$IMAGE_REPO" \
  --set image.tag="$TAG" \
  "$FLAG" --wait --timeout "$TIMEOUT" \
  --history-max 10 \
  ${1+"$@"}  # extra args; this form is safe with "set -u" on macOS bash 3.2

ok "$TENANT deployed"
hm history "$TENANT" -n "$TENANT" --max 5
