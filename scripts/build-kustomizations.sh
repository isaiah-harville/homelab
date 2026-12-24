#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

roots=(apps clusters infrastructure)

build() {
  local folder=$1 problem
  if problem=$(kubectl kustomize "$folder" 2>&1 >/dev/null); then
    return
  fi
  echo "$folder/kustomization.yaml:1:1 ${problem//$'\n'/ }"
  return 1
}
export -f build

{
  find "${roots[@]}" -name kustomization.yaml -exec dirname {} +
  grep -rhoE '^  path: "?\./(apps|clusters|infrastructure)/[^" ]+' --include='*.yaml' "${roots[@]}" | sed -E 's#.*"?\./##'
} | sort -u | xargs -P 8 -I{} bash -c 'build "$1"' _ {}
