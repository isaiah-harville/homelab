#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

uvx pre-commit run --all-files
uv run --locked python scripts/check_policy.py
uv run --locked ruff check scripts
uv run --locked ruff format --check scripts
for path in clusters/homelab/apps clusters/homelab/infra clusters/homelab/flux-system; do
  kubectl kustomize "$path" >/dev/null
done
for ks in $(find apps infrastructure -name ks.yaml | sort); do
  kubectl kustomize "$(dirname "$ks")/app" >/dev/null
done
terraform -chdir=terraform/omni fmt -check -recursive
