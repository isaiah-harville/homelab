# Homelab

GitOps repo for the homelab cluster. A self-hosted Omni manages the Talos Linux
machines, and Flux reconciles the Kubernetes layer.

## Layout

```
omni-server/      — Self-hosted Omni runbook; coreos/ builds its Fedora CoreOS host
talos/            — Talos image schematic, Omni template, and machine patches
terraform/omni/   — Terraform representation of the Omni cluster
clusters/homelab/ — Flux composition and cluster-specific secrets
infrastructure/   — Reusable cluster services and Flux sources
apps/             — In-repo workloads and external-repository releases
.github/workflows/ — Validation, devcontainer publishing, and Terraform automation
```

## Cluster

Flux reconciles from `clusters/homelab/`; Talos and Omni manage provisioning.

```bash
# k8s layer (Flux)
flux reconcile source git flux-system -n flux-system
flux get kustomizations -A

# machine layer (Omni)
omnictl kubeconfig --cluster homelab     # fetch kubeconfig
omnictl get machines                     # machine inventory
```

Bring-up runbooks: [`omni-server/README.md`](omni-server/README.md) (management
plane) then [`talos/README.md`](talos/README.md) (cluster).

## Documentation

The documentation site is built with [Zensical](https://zensical.org). It
includes the repository READMEs as runbooks:

```bash
uv sync
uv run python scripts/generate_reference.py
uv run zensical serve
```

## Storage

Longhorn provides block storage on the nodes. Volumes keep three replicas by
default, one per node, so any single node can fail without data loss. Daily
snapshots and weekly off-site backups to Cloudflare R2 are described in
[Storage](docs/operations/storage.md) and [Backup and recovery](docs/operations/backups.md).

## Monitoring

kube-prometheus-stack runs Prometheus, Alertmanager and Grafana. Prometheus
keeps 15 days of metrics. Alertmanager emails warnings and critical alerts.
See [Monitoring](docs/operations/monitoring.md).

## Validation

Run the repository check before committing. CI runs the same checks:

```bash
scripts/check.sh
```

## Devcontainer

The `mono` devcontainer includes Docker, kubectl/Helm, Talos tooling, Python/uv,
Rust, Node.js, and pnpm.
It is published to `ghcr.io/isaiah-harville/homelab/mono:latest`.
