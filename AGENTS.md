# AGENTS.md

GitOps repo for the homelab Talos cluster. Flux applies `clusters/homelab/`.

Check: `scripts/check.sh`

## Layout

- `apps/<namespace>/<app>/`: `ks.yaml` (Flux Kustomization) and `app/`
- `infrastructure/<namespace>/<component>/`: cluster plumbing, same shape
- `infrastructure/sources/`: Helm and OCI repositories
- `clusters/homelab/`: Flux composition and shared secrets
- `talos/`, `terraform/omni/`: Talos machines and the Omni cluster
- `omni-server/`: the Omni host
