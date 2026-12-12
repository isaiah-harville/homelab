# AGENTS.md

Operational knowledge for working in this repo. Read this before making changes.

## What this is

GitOps repo for a **Talos Linux cluster** (the "homelab" cluster) managed by a
**self-hosted Omni**. **Flux** reconciles everything at the k8s layer from
`clusters/homelab/`. Nothing k8s-side is applied by hand — you change YAML,
commit, and Flux converges the cluster. Don't `kubectl apply` to make a change
stick; edit the repo.

The machine/OS layer is **Talos** (immutable and API-driven; no SSH or mutable
host configuration). Omni applies the lifecycle operations, while
`terraform/omni/` declares the cluster topology and shared Talos patches.

## Layout

```
omni-server/         Self-hosted Omni runbook — the management plane
omni-server/coreos/  The Omni host: Fedora CoreOS from one Butane file (+ Ignition, ISO)
talos/               Talos image schematic + Omni cluster template + machine-config patches
terraform/omni/      Terraform for the Omni cluster (GitOps for the cluster template)
clusters/homelab/    Flux composition (Kustomizations, cluster-specific secrets, patches)
infrastructure/<ns>/<component>/ Cluster plumbing, same shape as apps/ (see infrastructure/README.md)
infrastructure/sources/ Flux HelmRepository/OCIRepository objects
apps/<ns>/<app>/     One folder per app, grouped by namespace: ks.yaml + app/ (see below)
```

## Provisioning: Talos + Omni

Talos patches under `talos/omni/patches/` provide the declarative machine
configuration.

1. **Omni** (`omni-server/`) is the management plane. It runs in Docker *outside*
   the cluster (must survive a node wipe), retains its independent Dex static
   break-glass login, and terminates the SideroLink WireGuard tunnel machines
   join through. The in-cluster Authentik deployment does not manage Omni/Dex.
   The host (10.1.10.88, a Dell Latitude run lid-closed) is Fedora CoreOS
   built from one Butane file, `omni-server/coreos/omni.bu`. It replaced a
   Docker Compose stack on Ubuntu and its Ansible playbook on 2026-11-25. On
   that host:
   - Omni, Dex and lego run as Docker containers from systemd units. Image
     pins (tag@digest) live in `coreos/versions.yaml`, which Flux's
     `omni-host` image automation bumps.
   - Secrets come from `coreos/secrets.sops.yaml`. `render.sh` decrypts them
     into the Ignition config at build time, and `make iso` builds an
     auto-installing ISO (`coreos/INSTALL-ISO.md` is the step-by-step guide).
   - Changing the host means a reinstall, which keeps the LUKS `omni-data`
     partition (`/var/lib/omni`). Image bumps are applied by the
     `omni-sync` timer, which backs up first.
   - The host is also the PXE server: TFTP-only dnsmasq plus an iPXE with an
     embedded script, chaining a menu built from `coreos/pxe/boot.ipxe.tmpl`. UniFi
     keeps DHCP (Network Boot → the Omni host, `ipxe.efi`). The host builds
     the menu itself (`pxe-menu.timer`) from its own Omni's media presets,
     with a service account key in `secrets.sops.yaml`
     (`coreos/pxe/set-service-account.sh`). **Never commit a filled-in menu:**
     its Image Factory URLs reveal Omni's join token, and this repo is public.

   Read `omni-server/coreos/README.md` (findings section) before changing
   partitions, LUKS or SELinux there. Several Ignition settings are
   load-bearing.
2. **Talos image** (`talos/image/schematic.yaml`) is an Image Factory schematic
   pinning the system extensions Longhorn needs (`iscsi-tools`, `util-linux-tools`).
   Every node also gets `siderolabs/kata-containers` through Terraform, for
   the `kata` RuntimeClass (`infrastructure/kube-system/kata/`) that runs
   untrusted pods in a microVM; see `talos/README.md`.
3. **Cluster template** (`talos/omni/cluster-template.yaml`) defines the topology
   (3 laptops control-plane/etcd; thinkcentre-01 and an i5-9500T box as workers) and pins the
   Talos + k8s versions. Machine-config **patches** live in `talos/omni/patches/`:
   - `controlplane-vip.yaml` — floating API VIP **10.1.10.9**.
   - `kubernetes-oidc.yaml` — trust Authentik ID tokens and map its groups with
     the `oidc:` prefix; Kubernetes RBAC remains the authorization boundary.
   - `allow-scheduling.yaml` — run workloads on control-plane nodes (needed for
     Longhorn's 3-replica anti-affinity with only 2 dedicated workers).
   - `install-*.yaml` — per-machine OS disk selectors.
   - `longhorn-disk.yaml` + `longhorn-storage-node.yaml` — claim and label
     dedicated Longhorn disks.
   - `longhorn-root-disk.yaml` + `longhorn-storage-node.yaml` — expose and label
     the intentionally selected single-disk storage nodes.

   Full bring-up runbook: `talos/README.md`. When topology changes, update both
   `talos/omni/cluster-template.yaml` and `terraform/omni/locals.tf`.
4. **Upgrades / node health / reboots** are driven from Omni (rolling, one node at
   a time). Order matters: Omni first (its release caps the Talos minor), then
   `talos_version`, then `k8s_version`, each in its own change (Omni rejects
   Talos and Kubernetes together). See `docs/operations/upgrades.md`.

The kubeconfig comes from Omni (`omnictl kubeconfig --cluster homelab`), and Flux
is bootstrapped onto the cluster from this repo.

## Terraform for Omni + self-hosted runner

`terraform/omni/` manages the Omni cluster (cluster, machine sets, node
assignments, config patches) with the `siderolabs/omni` provider — the GitOps
path for what `omnictl cluster template sync` does by hand. It **reads the same
patch files** under `talos/omni/patches/`, so patch content stays single-sourced;
keep `terraform/omni/locals.tf` and `cluster-template.yaml` topologies in step.

Jobs run on an **in-cluster GitHub Actions self-hosted runner** (ARC,
`infrastructure/arc-systems/actions-runner-controller/app/`, namespaces `arc-systems` /
`arc-runners`) so they can reach the **LAN-only** Omni. The runner pod gets
`OMNI_*` creds via `envFrom` the `omni-terraform` SOPS secret (+ a `github_token`
PAT in `github-config`), so the workflow needs no GitHub secrets. The Omni key
renews itself monthly (`.github/workflows/omni-service-account-renewal.yaml`
re-encrypts `omni-terraform.sops.yaml` and merges it).
`.github/workflows/terraform.yaml`: plan on PR, apply on merge to `main`.
**State** lives in a **Kubernetes Secret** (`tfstate-default-omni-homelab` in
`arc-runners`) via the Terraform `kubernetes` backend — the runner reaches it with
the `terraform` ServiceAccount (`terraform-rbac.yaml`) + `KUBE_IN_CLUSTER_CONFIG`.
Omni is the real source of truth, so lost state is re-`import`ed, never
catastrophic.

The provider is **pre-release** (`0.1.0-beta.0`); reference machine sets by
`.id`, not `.name` (see `docs/decisions/omni-resource-identity.md`), and treat
any planned replacement of an Omni resource as a stop sign. ARC and its SOPS secrets are enabled in
`clusters/homelab/infra/kustomization.yaml`, the live cluster has been imported,
and `terraform plan` is clean — so CI may apply. Full setup and recovery steps are
in `terraform/omni/README.md`. Keep `cluster-template.yaml` as the manual fallback
while the provider remains alpha (Terraform reads the same patch files, so a
one-off `omnictl cluster template sync` after editing patches keeps them aligned).

## Flux reconcile order

`clusters/homelab/flux-system/*.kustomization.yaml` define the Flux Kustomizations
and their `dependsOn` chain:

```
sources → infra ─┬→ issuers → certificates → apps
                 ├→ metallb-config
                 └───────────────────────────↗
```

(`apps` waits on `certificates`, `infra`, and `sources`.) The `infra` and `apps`
Kustomizations set `decryption.provider: sops` (secretRef `sops-age`) — the others
carry no encrypted resources. `infra` has `healthChecks` on the core HelmReleases;
`issuers`/`certificates` use `healthCheckExprs` on the cert-manager CRs.

Flux Operator provides controller lifecycle management, status reporting, and
its web UI at `https://flux.int.harville.dev`. The in-cluster
`flux-operator-mcp` service is read-only. Codex uses `.codex/config.toml` and the
local `flux-operator-mcp` binary with the user's kubeconfig; prefer its reporting
and reconcile tools for Flux operations, but keep persistent resource changes in
Git.

Flux Operator owns the Flux controllers and root Git sync through
`flux-instance.yaml`, which follows the supported `2.8.x` distribution. The
former CLI-bootstrap `gotk-components.yaml` and `gotk-sync.yaml` manifests were
removed only after `FluxInstance/flux` reported Ready and `flux trace
kustomization flux-system` confirmed the root object was not managed by Flux.
Do not recreate generated bootstrap manifests alongside the operator-owned
instance.

## App layout

```
apps/<namespace>/
  kustomization.yaml     # namespace.yaml + each <app>/ks.yaml
  namespace.yaml         # Pod Security + reloader labels live here
  <app>/
    ks.yaml              # the app's own Flux Kustomization (flux-system)
    app/                 # what it applies: manifests, kustomization.yaml, *.sops.yaml
```

`clusters/homelab/apps/kustomization.yaml` lists the namespace folders plus the
shared secrets in `./secrets`. The root `apps` Flux Kustomization only creates
namespaces and the per-app Kustomizations (`wait: false`); each app then
reconciles, health-checks and fails on its own, so one broken app doesn't hold
back changes to the rest.

## Adding an app (the common task)

1. Create `apps/<namespace>/<name>/app/` with:
   - `helmrelease.yaml` — `HelmRelease` with the standard `install`/`upgrade`
     remediation block (copy from `apps/primer/primer/app/helmrelease.yaml`).
     Every HelmRelease sets both `install.crds` and `upgrade.crds` to
     `CreateReplace`; this lets Flux update CRDs shipped in a chart's `crds/`
     directory instead of Helm's default upgrade behavior silently skipping
     them.
     Use a semver range that admits compatible updates but stops before the
     chart's next breaking version. Avoid `*` and exact patch pins. Stateful
     systems and `0.x` charts may deliberately use a narrower minor-version
     boundary when their upstream upgrade process requires review.
   - `kustomization.yaml` listing the resources. Leave namespaces out of the
     manifests; `targetNamespace` in `ks.yaml` sets them.
   - `ingress.yaml` (optional) — standalone Ingress (see conventions below).
   - `<secret>.sops.yaml` for secrets only this app uses.
2. Add `apps/<namespace>/<name>/ks.yaml` (copy a sibling's): `path` to `app/`,
   `targetNamespace`, and `decryption` if `app/` has SOPS files. Add
   `dependsOn` only for a real ordering need.
3. New namespace? Add `apps/<namespace>/{namespace.yaml,kustomization.yaml}` and
   list the folder in `clusters/homelab/apps/kustomization.yaml`.
4. If the chart is from a new Helm repo, add a `HelmRepository` under
   `infrastructure/sources/` and register it in that dir's `kustomization.yaml`.

## Apps from external repos

Some apps (`swing-thoughts`, `innerswings-api`, `harville-labs/website`) are reconciled from their **own GitHub
repositories**. Their `app/` holds:

- `gitrepository.yaml` — a Flux `GitRepository` (in `flux-system`) for the app's repo.
- `release.kustomization.yaml` — a Flux `Kustomization` named `<app>-upstream`
  whose `spec.path` points at a deploy dir **inside that external repo**.
- `ingress.yaml` — the Ingress lives here, not upstream.

Because `app/` spans namespaces, these `ks.yaml` files set no `targetNamespace`;
each manifest names its own. `openvitae` and `hatch` are similar but ship a Helm
chart, so their `app/` holds a `GitRepository` and a `HelmRelease` instead.

## Ingress conventions

- **Internal** services: `ingressClassName: traefik-internal`, host `*.int.harville.dev`.
  Reaches the LAN via the traefik-internal LoadBalancer at **10.1.10.251**.
  It also has a raw TCP entrypoint `ssh` on port **2222**, used by hatch's
  `IngressRouteTCP`; a new TCP service gets its own entrypoint and port.
- **Public** services: `ingressClassName: traefik-public`, host `*.harville.dev`.
  LoadBalancer at **10.1.10.252**.
- TLS: give the Ingress `tls: [{hosts: [...]}]` and **no** `secretName`. The
  `default` TLSStore (`infrastructure/certificates/certificates/app/`) serves the wildcard
  certificate, and `websecure` is Traefik's only default entrypoint; plain HTTP
  redirects to HTTPS. This applies to chart-rendered Ingresses too.
- **Authentik SSO** on an internal app: annotation
  `traefik.ingress.kubernetes.io/router.middlewares: authentik-authentik-forwardauth@kubernetescrd`.
  Don't put forwardauth in front of services that authenticate themselves via API
  (S3 access keys, `docker login`) — clients can't traverse it.
- Headlamp is the deliberate exception: its internal Ingress has no ForwardAuth
  middleware so the UI and short-lived token login remain reachable during an
  Authentik outage. Normal access still uses Headlamp's native Authentik OIDC flow
  and per-user Kubernetes RBAC; see `docs/operations/authentication.md`.
- **Homepage** dashboard discovery: `gethomepage.dev/*` annotations on the Ingress.
- Primer only has the authenticated public route `primer.harville.dev`; do not
  add an internal duplicate.

## TLS / certificates

- One wildcard `Certificate` `harville-wildcard` (`infrastructure/certificates/certificates/app/`)
  via cert-manager + the `letsencrypt-dns` ClusterIssuer (Cloudflare DNS-01).
  Covers `*.harville.dev`, `*.int.harville.dev`, `harville.ai`, `*.harville.ai`, `*.int.harville.ai`,
  `innerswings.com`, `*.innerswings.com`, `pigeonwire.app`,
  `*.pigeonwire.app`, `switchback.sh`, `*.switchback.sh`, `verusdatum.dev`, and
  `*.verusdatum.dev`.
- Secret `harville-wildcard-shared-tls` stays in the `certificates` namespace.
  Both Traefik instances serve it through the `default` TLSStore beside it, so
  an Ingress in any namespace gets it with `tls: [{hosts: [...]}]` and no
  `secretName`. A new namespace needs no copy of the certificate.
- **Omni is external and can't use this in-cluster cert.** Its host mints its own
  `*.int.harville.dev` cert with **lego (Cloudflare DNS-01)**, same token, independent
  renewal — see `omni-server/README.md`. The CoreOS host does the same, with the
  token in `omni-server/coreos/secrets.sops.yaml`.

## Storage (Longhorn on Talos)

- Longhorn is the **default StorageClass** (`longhorn`); `local-path` is pinned
  non-default. Omit `storageClassName` to get Longhorn, or name it explicitly.
- **Data path is `/var/mnt/longhorn`** (Helm `defaultDataPath`). On Talos that's a
  **dedicated disk** mounted via `UserVolumeConfig` (NOT the deprecated
  `machine.disks`), made visible to Longhorn's pods by a kubelet `extraMounts` bind —
  both in `talos/omni/patches/longhorn-disk.yaml`. Intentionally selected
  single-disk nodes use `longhorn-root-disk.yaml`, which exposes a directory on
  Talos's persistent EPHEMERAL partition without claiming another disk. Every
  storage node also needs `longhorn-storage-node.yaml`, because Longhorn only
  creates disks on labeled nodes. Longhorn needs the `iscsi-tools` +
  `util-linux-tools` system extensions from `talos/image/schematic.yaml`.
- `defaultReplicaCount: 3` + strict anti-affinity → one replica per node, any single
  node can fail with no data loss. Disks auto-create per node (30% reserved).
- The default recurring-job group retains seven daily snapshots and runs weekly
  filesystem trim. These snapshots are local recovery points, not off-cluster
  backups.
- `longhorn-single` is one replica, deleted with its PVC and never snapshotted
  (Longhorn `rolling` group: no snapshots, daily trim). Use it for data that is
  cheap to lose, like Loki's logs.
- **Re-downloadable data uses `longhorn-single`**: model weights and caches,
  re-pullable datasets, anything an app fetches again on start. Never put a
  database or user data on it. An existing PVC can't change StorageClass, so
  set its Longhorn volume to one replica instead (`docs/operations/storage.md`).
- `longhorn-retain` is available for new critical PVCs that should survive an
  accidental claim deletion and uses best-effort data locality. Existing PVCs
  cannot change StorageClass in place.
- Off-site backup covers only volumes in the `offsite` group: a weekly
  `weekly-backup` RecurringJob writes them to Cloudflare R2
  (`backuptarget.yaml`). A PVC opts in with
  `recurring-job-group.longhorn.io/offsite: enabled` and keeps its `default`
  label. Every other volume, CloudNativePG included, has no Longhorn backup.
  Do not use the in-cluster, Longhorn-backed SeaweedFS service as a backup
  target; that is a circular dependency.
- Consequence: data on Longhorn is ~3x amplified. For an app that does its **own**
  replication (e.g. SeaweedFS), run it **single-replica** and let Longhorn provide
  redundancy — don't stack app-level replication on top of Longhorn-level replication.

## Pod Security (Talos)

Talos enforces Pod Security **baseline** by default (kube-system exempt). Namespaces
that run privileged pods are labeled `pod-security.kubernetes.io/enforce: privileged`
in each folder's `namespace.yaml` (`infrastructure/<ns>/`, `apps/<ns>/`): **longhorn-system** (engine/
manager), **metallb-system** (speaker: hostNetwork + NET_RAW), **monitoring**
(node-exporter: hostNetwork/hostPath), **home-automation** (Home Assistant and OTBR:
hostNetwork), **media** (gluetun VPN sidecars: NET_ADMIN), **tailscale** (Connector
subnet router: sysctls + NET_ADMIN), **hatch** (Docker workspaces' dockerd, kept
in Kata VMs by hatch's admission policies). Add the label if you introduce another
privileged workload's namespace, or Talos baseline will block its pods.
Every other namespace carries `enforce: baseline` and `warn`/`audit: restricted`,
so a new workload that falls short of restricted shows up in API server warnings
and audit logs. Pods set `seccompProfile: RuntimeDefault` at the pod level.

## Network policies

CloudNativePG pods (`postgres.networkpolicy.yaml` beside each cluster) accept
traffic only from their namespace, `cnpg-system` and `monitoring`. SeaweedFS
(`apps/seaweedfs/seaweedfs/app/networkpolicy.yaml`) accepts S3 only from an
allow-listed set of namespaces. **A new S3 client's namespace must be added to
that list**, or its requests time out. There is no cluster-wide default-deny.

## Secrets (SOPS + age)

- Encrypted with **SOPS/age**; recipient public key is in `.sops.yaml`. The creation
  rule matches files under `secrets/` dirs and `*.sops.yaml`, and encrypts `^(data|stringData)$`.
- To add a secret: write the plaintext `Secret` manifest under
  `clusters/homelab/.../secrets/`, then `sops --encrypt --in-place <file>` (run from repo
  root so `.sops.yaml` is picked up). The age **private** key is not in Git; the
  cluster has a copy in the `sops-age` Secret. Keep a secure external backup for
  cluster recovery. Local decryption requires that identity: on the workstation
  it is the gitignored `.agekey` at the root of the main checkout
  (`export SOPS_AGE_KEY_FILE=~/Projects/homelab/.agekey`; worktrees don't have
  their own copy).
- yamllint/pre-commit excludes `secrets/` dirs and `*.sops.yaml`.
- During a cluster rebuild, restore the `sops-age` Secret in `flux-system` before
  reconciling `infra` or `apps`; both Kustomizations require it for decryption.
- **Where secrets live:** a secret used by one app is `<name>.sops.yaml` in that
  app's `app/`. A secret several namespaces need lives once in
  `clusters/homelab/apps/secrets/` (namespace `flux-system`) and reflector copies
  it to the namespaces listed in its `reflection-auto-namespaces` annotation.
- **Rollout-on-secret-change:** Reloader restarts any Deployment/StatefulSet
  whose Secret or ConfigMap changes, in namespaces labeled
  `reloader.stakater.com/enabled: "true"` (set in each `namespace.yaml`). No
  per-app wiring needed.

## Networking (MetalLB)

- Pool `lab-lb-pool` = **10.1.10.251–10.1.10.252** (only 2 IPs, both consumed by
  traefik-internal/.251 and traefik-public/.252). Need a new LoadBalancer IP? Expand
  the pool in `infrastructure/metallb-system/metallb-config/app/ipaddresspool.yaml`. Prefer routing
  through an existing Traefik ingress instead of claiming a new LB IP.
- The control-plane API VIP (**10.1.10.9**) is served by Talos itself (see
  `controlplane-vip.yaml`), not MetalLB.

## Services worth knowing

- **traefik** — two instances: `traefik-internal` (LAN) and `traefik-public`.
- **cert-manager** + **letsencrypt-dns** ClusterIssuer (Cloudflare DNS-01).
- **reflector** (emberstack) — copies shared Secrets from `clusters/homelab/apps/secrets/`
  into the namespaces in their `reflection-auto-namespaces` annotations.
- **longhorn** — distributed block storage / default SC.
- **flux-operator** — Flux status reporting and UI at `flux.int.harville.dev`.
- **flux-operator-mcp** — read-only in-cluster Flux MCP service; Codex uses the
  project-configured local MCP binary.
- **authentik** — HA SSO/OIDC/ForwardAuth provider. Git-managed blueprints own
  application/provider configuration; Omni/Dex remains independent.
- **homepage** — dashboard, auto-populated from `gethomepage.dev/*` ingress annotations.
- **searxng** — self-hosted metasearch (`http://searxng:8080`). Primer's tool
  calling reaches it through `mcp-searxng` (`apps/searxng/searxng/app/mcp.yaml`),
  which admits only Primer's Chat.
- **tailscale-operator** — remote access for friends and the SRE bot: the
  Kubernetes API through its auth-mode proxy (`homelab-k8s`, impersonating
  `tailnet:*` groups) and a subnet route to traefik-internal only. Tailnet
  policy lives in the Tailscale admin console, not here (it holds friends'
  emails). See `docs/operations/remote-access.md`.
- **kube-prometheus-stack** — monitoring (Grafana/Prometheus/Alertmanager).
- **loki** + **alloy** — pod logs and Kubernetes events, 14-day window, queried
  from Grafana; Loki is single-replica on `longhorn-single`.
- **metrics-server** — Kubernetes resource metrics for `kubectl top` and consumers.
- **actions-runner-controller** — the `homelab` GitHub Actions runner scale set.
- **seaweedfs** — S3 object storage, `s3.int.harville.dev`, buckets `general`/`backups`.
  `opendiagnostics-weights` is publicly readable (anonymous `Read`, no `List`) at
  `diagnostics.harville.dev/opendiagnostics-weights/`, GET and HEAD only; only that path is
  routed publicly.
- **vllm-router** — OpenAI-compatible inference at `vllm.int.harville.dev`
  (no API key required), consumed by Primer. See "GPU / vLLM" below.
- **primer** — cited answers over private document libraries, public at
  `primer.harville.dev`. See `docs/apps/primer.md`.
- **hatch** — SSH workspaces for agents in Kata microVMs on agent-sandbox; SSH
  at `hatch.int.harville.dev:2222` (a TCP entrypoint on traefik-internal), MCP
  at `hatch.harville.dev/mcp`. NetworkPolicy isn't enforced yet, so it is
  single-user. See `docs/apps/hatch.md`.

## GPU / vLLM

Two cluster nodes have a discrete NVIDIA GPU: `talos-h5j-x2r` (Quadro T1000
Mobile) and `talos-6t5-q1d` (RTX A2000 Mobile), both control planes. Talos is
immutable, so the driver arrives as the `nonfree-kmod-nvidia-production` and
`nvidia-container-toolkit-production` system extensions plus
`talos/omni/patches/nvidia-gpu.yaml`. No workload uses either card, so the
cluster runs no NVIDIA GPU operator: nodes advertise no `nvidia.com/gpu` and
no `nvidia` RuntimeClass exists. A GPU workload needs the operator back first
(see `talos/README.md`).

Both cards are **4GB** (`0x25b8` is the 4GB A2000, not the 8GB `0x25ba`).
`apps/inference/llama-cpp/app` runs a single model, Inkling 2 Mini (26B MoE,
~3B active, IQ4_NL, 128k context), on CPU on `talos-6t5-q1d` (64GB), fronted by
`apps/inference/vllm-router/app`. It needs llama.cpp b12600 or later; the image is pinned by digest
because that build was published untagged. The old WSL box (`harvi-desktop`, `10.1.10.20`)
is gone. See `docs/apps/primer.md`.

Embeddings deliberately stay on CPU (`apps/primer/primer/app/embeddings.yaml`,
`bge-small-en-v1.5`): the model is 33M parameters, and keeping it off the card
leaves the whole GPU for chat.

## Ops cheatsheet

```bash
# Reconcile from git
flux reconcile source git flux-system -n flux-system
flux reconcile kustomization flux-system -n flux-system --with-source

# Status
flux get kustomizations -A
kubectl -n flux-system describe kustomization infra

# Unstick a wedged kustomization
kubectl -n flux-system rollout restart deployment/kustomize-controller

# Cluster access + lifecycle
omnictl kubeconfig --cluster homelab     # (re)fetch kubeconfig
omnictl get machines                     # machine inventory
# Terraform declares topology; Omni performs rolling lifecycle operations.
```

## Validation

```bash
uvx pre-commit run --all-files
kubectl kustomize clusters/homelab/apps >/dev/null
kubectl kustomize clusters/homelab/infra >/dev/null
kubectl kustomize clusters/homelab/flux-system >/dev/null
terraform -chdir=terraform/omni fmt -check -recursive
```
