#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Run from inside the Ubuntu LXC as root: sudo ./install.sh" >&2
  exit 1
fi
if [[ ! -d /run/systemd/system ]]; then
  echo "systemd is not running in this container. Start/configure the LXC first." >&2
  exit 1
fi
if [[ $(dpkg --print-architecture) != amd64 ]]; then
  echo "The official LAZEYKA Linux .deb currently supports amd64 only." >&2
  exit 1
fi

SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y apparmor ca-certificates curl dbus-x11 iproute2 python3 xauth xvfb

# Install the signed-by-GitHub-release package, checking both the published
# checksum file and GitHub's immutable asset digest before apt touches the file.
PACKAGE="$TMP_DIR/LAZEYKA_amd64.deb"
python3 "$SOURCE_DIR/scripts/download_latest_deb.py" "$PACKAGE"
apt-get install -y "$PACKAGE"
bash "$SOURCE_DIR/scripts/configure-apparmor.sh"

if ! getent passwd lazeyka >/dev/null; then
  useradd --system --user-group --create-home --home-dir /var/lib/lazeyka --shell /usr/sbin/nologin lazeyka
fi
install -d -o lazeyka -g lazeyka -m 0750 /var/lib/lazeyka
install -d -o lazeyka -g lazeyka -m 0700 /var/lib/lazeyka/.config/lazeyka

# LAZEYKA reads lan.json from Electron's userData directory. This enables its
# own built-in Pult and LAN proxy at app startup; the app generates a random
# Pult access token on first startup.
python3 - <<'PY'
import json
import os
import tempfile
from pathlib import Path
path = Path('/var/lib/lazeyka/.config/lazeyka/lan.json')
try:
    settings = json.loads(path.read_text(encoding='utf-8'))
except (FileNotFoundError, json.JSONDecodeError):
    settings = {}
settings.setdefault('hubPort', 20900)
settings.setdefault('proxyPort', 20901)
settings['autostart'] = True
settings['remote'] = True
settings['share'] = True
path.parent.mkdir(parents=True, exist_ok=True)
fd, temporary = tempfile.mkstemp(prefix='.lan-', dir=path.parent)
try:
    with os.fdopen(fd, 'w', encoding='utf-8') as stream:
        json.dump(settings, stream, ensure_ascii=False, indent=2)
        stream.write('\n')
        stream.flush()
        os.fsync(stream.fileno())
    os.chmod(temporary, 0o600)
    os.chown(temporary, 0, 0)
    os.replace(temporary, path)
finally:
    if os.path.exists(temporary):
        os.unlink(temporary)
PY
chown -R lazeyka:lazeyka /var/lib/lazeyka/.config
chmod 0700 /var/lib/lazeyka/.config/lazeyka
chmod 0600 /var/lib/lazeyka/.config/lazeyka/lan.json

# The original app calls pkexec for these narrowly-scoped, argument-validating
# helpers. This rule lets the dedicated headless app user operate them without
# an invisible password dialog in Xvfb.
install -d -m 0755 /etc/polkit-1/rules.d
install -m 0644 "$SOURCE_DIR/systemd/49-lazeyka-lxc.rules" /etc/polkit-1/rules.d/49-lazeyka-lxc.rules

install -d -m 0755 /usr/local/lib/lazeyka /usr/local/bin /usr/local/sbin
install -m 0644 "$SOURCE_DIR/scripts/download_latest_deb.py" /usr/local/lib/lazeyka/download_latest_deb.py
install -m 0755 "$SOURCE_DIR/scripts/configure-apparmor.sh" /usr/local/lib/lazeyka/configure-apparmor.sh
install -m 0755 "$SOURCE_DIR/scripts/lazeyka-lan-url" /usr/local/bin/lazeyka-lan-url
install -m 0755 "$SOURCE_DIR/scripts/lazeyka-lan-start" /usr/local/bin/lazeyka-lan-start
install -m 0755 "$SOURCE_DIR/scripts/lazeyka-lan-stop" /usr/local/bin/lazeyka-lan-stop
install -m 0755 "$SOURCE_DIR/scripts/update-lazeyka.sh" /usr/local/sbin/update-lazeyka
install -m 0644 "$SOURCE_DIR/systemd/lazeyka-headless.service" /etc/systemd/system/lazeyka-headless.service

if ! command -v lazeyka >/dev/null; then
  echo "The LAZEYKA package installed, but /usr/bin/lazeyka was not found." >&2
  exit 1
fi

systemctl daemon-reload
systemctl enable --now lazeyka-headless.service
sleep 2
/usr/local/bin/lazeyka-lan-start
printf '\nInstalled. Allow TCP 20900 (Pult) and 20901 (proxy) from trusted LAN clients in Proxmox firewall.\n'
printf 'Update later with: sudo /usr/local/sbin/update-lazeyka\n'
