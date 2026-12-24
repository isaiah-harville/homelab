#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
name=pxe-menu
ttl=${TTL:-8760h}

if omnictl serviceaccount list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -qx "$name"; then
  out=$(omnictl serviceaccount renew "$name" --ttl "$ttl")
else
  out=$(omnictl serviceaccount create "$name" --role Admin --ttl "$ttl")
fi
key=$(sed -nE 's/^OMNI_SERVICE_ACCOUNT_KEY=//p' <<<"$out")
[[ -n $key ]] || { echo "omnictl printed no OMNI_SERVICE_ACCOUNT_KEY" >&2; exit 1; }

printf '%s' "$key" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))' |
  sops set --value-stdin secrets.sops.yaml '["stringData"]["omni_pxe_service_account_key"]'
echo "stored the $name key in secrets.sops.yaml (TTL $ttl); commit it and reinstall"
