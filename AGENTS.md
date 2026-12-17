# AGENTS.md

GitOps repo for the `homelab` Talos cluster. Flux reconciles everything under
`clusters/homelab/`. Change YAML and commit; never `kubectl apply` a change you
want to keep. Omni manages the Talos machines, and `terraform/omni/` declares
the cluster topology.

## Commands

```bash
scripts/check.sh                 # pre-commit, policy, ruff, every kustomize render, terraform fmt
omni-server/coreos/check.sh      # when changing the Omni host (needs shellcheck and skopeo)
omnictl kubeconfig --cluster homelab
flux get kustomizations -A
```

## Layout

```
apps/<namespace>/<app>/ks.yaml + app/   one Flux Kustomization per app; copy a sibling
infrastructure/<namespace>/<component>/ cluster plumbing, same shape as apps/
infrastructure/sources/                 HelmRepository and OCIRepository objects
clusters/homelab/                       Flux composition, shared secrets in apps/secrets/
talos/                                  image schematic, Omni cluster template, machine patches
terraform/omni/                         Omni cluster as Terraform (plan on PR, apply on merge)
omni-server/                            the Omni host: Fedora CoreOS from one Butane file
scripts/check_policy.py                 repo invariants; each error says how to fix it
```

## Enforced invariants

`scripts/check.sh` and CI fail when these break.

| Invariant | Enforced by |
| --- | --- |
| HelmRelease: `crds: CreateReplace`, standard remediation, semver-range chart version | `check_policy.py` helmrelease_* |
| Ingress: TLS for every host, no `secretName`, class matches `*.int.*`, host covered by the wildcard cert | `check_policy.py` ingress_*, wildcard_secret_name |
| Namespaces have Pod Security labels; workloads use RuntimeDefault seccomp | `check_policy.py` |
| Every manifest is reachable from a Flux Kustomization; sources and GitRepositories in their place | `check_policy.py` |
| SOPS files are encrypted, and Kustomizations that apply them decrypt with `sops-age` | `check_policy.py` |
| `targetNamespace` owns namespaces in an app's manifests | `check_policy.py` |
| Cluster template and `terraform/omni/locals.tf` declare the same topology; machine sets referenced by `.id` | `policy_omni.py` |
| No Flux CLI bootstrap manifests (Flux Operator owns Flux) | `check_policy.py` |
| Manifests render; YAML lint; Terraform formatted | `scripts/check.sh` |

## Judgment calls

- **Chart versions.** Use a range that admits compatible updates and stops
  before the next breaking version. Stateful systems and `0.x` charts may use a
  narrower minor-version range.
- **New namespace.** Pod Security `privileged` only when a pod needs host
  access (hostNetwork, NET_ADMIN, hostPath). Otherwise `enforce: baseline`
  with `warn`/`audit: restricted`. Add `reloader.stakater.com/enabled: "true"`
  so Reloader restarts workloads when their Secrets or ConfigMaps change.
- **Ingress.** For Authentik SSO on an internal app, add the annotation
  `traefik.ingress.kubernetes.io/router.middlewares: authentik-authentik-forwardauth@kubernetescrd`.
  Don't put it in front of services that clients authenticate to by API (S3
  keys, `docker login`). Headlamp deliberately has none. `gethomepage.dev/*`
  annotations add the app to Homepage. A new raw TCP service gets its own
  Traefik entrypoint and port.
- **Load balancers.** MetalLB has two IPs, both used by Traefik. Route through
  Traefik instead of claiming a new IP.
- **Storage.** Longhorn (3 replicas) is the default. Use `longhorn-single` only
  for data that is cheap to re-fetch (model weights, caches, Loki logs), never
  for a database or user data. Use `longhorn-retain` for new critical PVCs. A
  PVC gets off-site backup only with the label
  `recurring-job-group.longhorn.io/offsite: enabled`. Never use the in-cluster
  SeaweedFS as a backup target. Run apps that replicate their own data with one
  app-level replica. See `docs/operations/storage.md`.
- **S3 clients.** SeaweedFS accepts S3 only from namespaces listed in
  `apps/seaweedfs/seaweedfs/app/networkpolicy.yaml`. Add a new client's
  namespace there or its requests time out.
- **Secrets.** A secret one app uses is `<name>.sops.yaml` in its `app/`. A
  secret several namespaces need lives once in `clusters/homelab/apps/secrets/`
  with a `reflection-auto-namespaces` annotation. Encrypt with
  `sops --encrypt --in-place <file>` from the repo root. Never decrypt or edit
  an encrypted file. Local decryption needs
  `SOPS_AGE_KEY_FILE=~/Projects/homelab/.agekey`.
- **Omni and Terraform.** The provider is pre-release. Treat any planned
  replacement of an Omni resource as a stop sign; see
  `docs/decisions/omni-resource-identity.md`. Upgrade Omni first, then
  `talos_version`, then `k8s_version`, each in its own change.
- **Omni host.** Read the findings in `omni-server/coreos/README.md` before
  changing partitions, LUKS or SELinux there. Never commit a filled-in PXE
  menu; its URLs reveal Omni's join token.
- **GPU.** Two control-plane nodes have 4 GB NVIDIA cards, but no GPU operator
  runs. A GPU workload needs the operator back first; see `talos/README.md`.
- **Flux MCP.** `flux-operator-mcp` is read-only. Keep resource changes in Git.
