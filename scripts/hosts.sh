#!/usr/bin/env bash
# Local DNS: points the demo domains at 127.0.0.1 so a browser can open them.
# (curl in the scripts uses --resolve and does not need this.)
#
# Usage: scripts/hosts.sh            # show the line to add
#        scripts/hosts.sh --apply    # add it to /etc/hosts (asks for sudo)
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"

LINE="127.0.0.1 user1.${BASE_DOMAIN} user2.${BASE_DOMAIN} user3.${BASE_DOMAIN} grafana.${BASE_DOMAIN}"
MARKER="# yotta-platform"

if [ "${1:-}" = "--apply" ]; then
  if grep -q "$MARKER" /etc/hosts; then
    ok "/etc/hosts already has the platform entries"
  else
    info "Adding to /etc/hosts (sudo password needed)"
    printf '%s %s\n' "$LINE" "$MARKER" | sudo tee -a /etc/hosts >/dev/null
    ok "Added: $LINE"
  fi
else
  echo "Add this line to /etc/hosts (or run: scripts/hosts.sh --apply):"
  echo "  $LINE"
fi
echo
echo "To make the browser trust the local certificates (optional, macOS):"
echo "  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ${CA_FILE#"$ROOT_DIR"/}"
