#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
failed=0
fail() {
  echo "FAIL: $*" >&2
  failed=1
}

echo "== shellcheck"
scripts=(render.sh check.sh set-dex-password.sh pxe/*.sh files/bin/*)
shellcheck -x -e SC1091,SC2016 --severity=warning "${scripts[@]}" || fail "shellcheck"

echo "== every local: file in omni.bu exists"
generated='^(secrets/|host\.env$|authorized_keys$|pxe/boot\.ipxe$)'
while read -r path; do
  [[ $path =~ $generated ]] && continue
  [[ -f $path ]] || fail "omni.bu references missing file $path"
done < <(sed -nE 's/^[[:space:]]*(local|contents_local):[[:space:]]*(.+)$/\2/p' omni.bu |
  grep -v '^-' | tr -d '"')
while read -r path; do
  [[ $path =~ $generated ]] && continue
  [[ -f $path ]] || fail "omni.bu references missing file $path"
done < <(grep -oE '^[[:space:]]+- local: .+' omni.bu | sed -E 's/.*local: //')

echo "== every \${VAR} in the templates is defined"
defined=$(sed -nE 's/^([A-Z_][A-Z0-9_]*)=.*/\1/p' host.env)
defined+=$'\n'"OMNI_IMAGE DEX_IMAGE LEGO_IMAGE TOOLS_IMAGE IPXE_BUILD_IMAGE"
mapfile -t templates < <(find files -type f ! -path 'files/bin/*')
templates+=(omni.bu)
for var in $(grep -hvE '^[[:space:]]*#' "${templates[@]}" | grep -oE '\$\{[A-Z_][A-Z0-9_]*\}' | tr -d '${}' | sort -u); do
  grep -qw "$var" <<<"$defined" || fail "\${$var} is used in a template but not set in host.env"
done

echo "== pinned images exist"
for key in omni dex lego tools ipxe-build; do
  ref=$(sed -nE "s/^[[:space:]]*$key:[[:space:]]*([^[:space:]#]+).*/\1/p" versions.yaml | head -n1)
  [[ -n $ref ]] || { fail "versions.yaml has no $key image"; continue; }
  if [[ $ref != *@sha256:* ]]; then
    fail "$key is not pinned by digest: $ref"
  fi
  if [[ $ref == *@sha256:* ]]; then
    want=${ref#*@} tagged=${ref%@*}
    got=sha256:$(skopeo inspect --raw "docker://$tagged" | sha256sum | cut -d' ' -f1)
    [[ $got == "$want" ]] || echo "note: $tagged now points at $got, not the pinned $want"
    skopeo inspect --raw "docker://${tagged%:*}@$want" >/dev/null || fail "$ref does not exist"
  else
    skopeo inspect --raw "docker://$ref" >/dev/null || fail "$ref does not exist"
  fi
done

echo "== iPXE scripts"
for f in pxe/boot.ipxe.tmpl pxe/embed.ipxe; do
  [[ $(head -n1 "$f") == '#!ipxe' ]] || fail "$f does not start with #!ipxe"
done
bad=$(grep -nE '^[[:space:]]*iseq ' pxe/boot.ipxe.tmpl pxe/embed.ipxe | grep -v '||' || true)
[[ -z $bad ]] || fail "iseq without || (ends the script when unequal): $bad"

if ((failed)); then
  exit 1
fi
echo "all checks passed"
