#!/usr/bin/env bash
# Variables here are used by the scripts that source this file.
# shellcheck disable=SC2034
# Shared settings and helpers, sourced by every script in this folder.
# Written for macOS's built-in bash 3.2 (no ${var,,}, no associative arrays).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ---- Settings (override with environment variables) -------------------------
CLUSTER_NAME="${CLUSTER_NAME:-yotta}"
KUBE_CONTEXT="${KUBE_CONTEXT:-k3d-${CLUSTER_NAME}}"
DOCKER_NETWORK="${DOCKER_NETWORK:-yotta-net}"
DOCKER_SUBNET="172.28.0.0/16"
DOCKER_IP_RANGE="172.28.0.0/24"     # dynamic IPs; Kafka uses fixed 172.28.1.10
IMAGE_REPO="${IMAGE_REPO:-ghcr.io/akshaynarayan777/tenant-site}"
BASE_DOMAIN="${BASE_DOMAIN:-example.com}"
KAFKA_CONTAINER="${KAFKA_CONTAINER:-kafka}"
KAFKA_TOPIC="${KAFKA_TOPIC:-website-events}"
CA_FILE="${CA_FILE:-$ROOT_DIR/platform/certs/ca.crt}"
PROOF_DIR="${PROOF_DIR:-$ROOT_DIR/docs/proof}"

# Pinned versions of platform components.
CERT_MANAGER_VERSION="${CERT_MANAGER_VERSION:-v1.19.4}"
KUBE_PROMETHEUS_STACK_VERSION="${KUBE_PROMETHEUS_STACK_VERSION:-87.19.2}"

# ---- Output helpers ---------------------------------------------------------
if [ -t 1 ]; then
  C_BLUE=$'\033[1;34m'; C_GREEN=$'\033[1;32m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_OFF=$'\033[0m'
else
  C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi
info() { printf '%s==>%s %s\n' "$C_BLUE" "$C_OFF" "$*"; }
ok()   { printf '%s ok%s %s\n' "$C_GREEN" "$C_OFF" "$*"; }
warn() { printf '%swarn%s %s\n' "$C_YELLOW" "$C_OFF" "$*" >&2; }
die()  { printf '%serror%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; exit 1; }

# ---- Tool wrappers (always target our cluster, never another context) -------
kc() { kubectl --context "$KUBE_CONTEXT" "$@"; }
hm() { helm --kube-context "$KUBE_CONTEXT" "$@"; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "'$1' is not installed. Install it with: $2"
}

# Helm 4 renamed --atomic to --rollback-on-failure. Use whichever this Helm has.
helm_major() { helm version --short 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/'; }
rollback_on_failure_flag() {
  if [ "$(helm_major)" -ge 4 ] 2>/dev/null; then echo "--rollback-on-failure"; else echo "--atomic"; fi
}

valid_tenant() { [[ "$1" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]]; }

require_tenant_arg() {
  [ -n "${1:-}" ] || die "missing tenant name (e.g. user1)"
  valid_tenant "$1" || die "invalid tenant name '$1' (lowercase letters, digits and '-')"
}

# base64 decode on both macOS and Linux.
b64decode() {
  if printf 'eA==' | base64 --decode >/dev/null 2>&1; then base64 --decode; else base64 -D; fi
}

# Writes the platform CA certificate to $CA_FILE so curl can verify TLS.
export_ca() {
  mkdir -p "$(dirname "$CA_FILE")"
  kc -n cert-manager get secret platform-ca -o jsonpath='{.data.ca\.crt}' | b64decode > "$CA_FILE"
  [ -s "$CA_FILE" ] || die "could not export the platform CA certificate"
}

ensure_ca() { [ -s "$CA_FILE" ] || export_ca; }

timestamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

new_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then uuidgen | tr '[:upper:]' '[:lower:]'
  elif [ -r /proc/sys/kernel/random/uuid ]; then cat /proc/sys/kernel/random/uuid
  else printf '%s-%s' "$(date +%s)" "$RANDOM"; fi
}
