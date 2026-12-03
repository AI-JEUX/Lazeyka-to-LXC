#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Run as root: sudo /usr/local/sbin/update-lazeyka" >&2
  exit 1
fi
if [[ $(dpkg --print-architecture) != amd64 ]]; then
  echo "The official Linux .deb currently supports amd64 only." >&2
  exit 1
fi

SERVICE=lazeyka-headless.service
WAS_ACTIVE=0
if systemctl is-active --quiet "$SERVICE"; then
  WAS_ACTIVE=1
  systemctl stop "$SERVICE"
fi
TMP_DIR=$(mktemp -d)
cleanup() {
  rm -rf "$TMP_DIR"
  if [[ $WAS_ACTIVE -eq 1 ]]; then
    systemctl start "$SERVICE" || true
  fi
}
trap cleanup EXIT

PACKAGE="$TMP_DIR/LAZEYKA_amd64.deb"
python3 /usr/local/lib/lazeyka/download_latest_deb.py "$PACKAGE"
DEBIAN_FRONTEND=noninteractive apt-get install -y "$PACKAGE"
/usr/local/lib/lazeyka/configure-apparmor.sh

if [[ $WAS_ACTIVE -eq 1 ]]; then
  systemctl start "$SERVICE"
  WAS_ACTIVE=0
  /usr/local/bin/lazeyka-lan-start
fi
