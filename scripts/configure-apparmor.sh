#!/usr/bin/env bash
set -euo pipefail

PROFILE=/etc/apparmor.d/lazeyka
LOCAL_RULES=/etc/apparmor.d/local/lazeyka

if [[ ! -f "$PROFILE" ]]; then
  echo "LAZEYKA AppArmor profile not found: $PROFILE" >&2
  echo "Cannot safely add the network permissions required by the built-in LAN Pult." >&2
  exit 1
fi
if ! grep -Eq '^[[:space:]]*include if exists <local/lazeyka>' "$PROFILE"; then
  echo "The LAZEYKA AppArmor profile does not include <local/lazeyka>: $PROFILE" >&2
  echo "Review the profile before enabling the built-in LAN Pult." >&2
  exit 1
fi
if ! command -v apparmor_parser >/dev/null 2>&1; then
  echo "apparmor_parser not found. Install the Ubuntu apparmor package first." >&2
  exit 1
fi

install -d -m 0755 /etc/apparmor.d/local
python3 - "$LOCAL_RULES" <<'PY'
import os
import sys
from pathlib import Path

path = Path(sys.argv[1])
required = [
    "network inet dgram,",
    "network inet6 dgram,",
    "network inet stream,",
    "network inet6 stream,",
]
existing = path.read_text(encoding="utf-8") if path.exists() else ""
lines = existing.splitlines()
missing = [rule for rule in required if rule not in lines]
if missing:
    with path.open("a", encoding="utf-8") as stream:
        if existing and not existing.endswith("\n"):
            stream.write("\n")
        stream.write("# Required for LAZEYKA's built-in LAN Pult, proxy, and DNS.\n")
        for rule in missing:
            stream.write(rule + "\n")
os.chmod(path, 0o644)
PY

# The LXC's nested AppArmor profile denies network sockets by default unless
# these narrowly-scoped IPv4/IPv6 TCP/UDP rules are loaded for LAZEYKA.
apparmor_parser -r "$PROFILE"
