#!/usr/bin/env bash
# Builds the website image on this Mac and loads it straight into the k3d
# cluster, so you can deploy before the GitHub pipeline is set up.
# The tag is saved to .local-image-tag and used by deploy-tenant.sh.
#
# Usage: scripts/build-local-image.sh
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

need docker "install Docker Desktop"
need k3d "brew install k3d"

if git -C "$ROOT_DIR" rev-parse --short HEAD >/dev/null 2>&1; then
  TAG="local-$(git -C "$ROOT_DIR" rev-parse --short HEAD)-$(date +%H%M%S)"
else
  TAG="local-$(date +%Y%m%d-%H%M%S)"
fi

info "Building $IMAGE_REPO:$TAG"
docker build --build-arg APP_VERSION="$TAG" -t "$IMAGE_REPO:$TAG" "$ROOT_DIR/app"

info "Importing the image into k3d cluster '$CLUSTER_NAME'"
k3d image import "$IMAGE_REPO:$TAG" -c "$CLUSTER_NAME"

echo "$TAG" > "$ROOT_DIR/.local-image-tag"
ok "Image ready: $IMAGE_REPO:$TAG"
