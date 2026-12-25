# Terraform — Omni cluster

Manages the **homelab** Omni cluster (cluster, machine sets, machine assignments,
config patches) with the [`siderolabs/omni`](https://registry.terraform.io/providers/siderolabs/omni)
provider. A self-hosted GitHub Actions runner in the cluster (ARC) runs
`terraform plan` on PRs and `terraform apply` on merge to `main`.

`talos/omni/cluster-template.yaml` is the manual fallback. Terraform reads the
same patch files under `talos/omni/patches/`, so patch content has one source.
Keep the two cluster definitions aligned.

## Layout

| File | What |
|------|------|
| `versions.tf`  | Provider pin + **Kubernetes state backend** (state Secret in-cluster) |
| `providers.tf` | `omni` provider (endpoint + SA key from env) |
| `locals.tf`    | Machine assignments, versions, and per-machine patch map |
| `cluster.tf`   | `omni_cluster`, control-plane + workers machine sets, node assignments |
| `patches.tf`   | `omni_config_patch` per the template (reads `../../talos/omni/patches/*.yaml`) |
| `extensions.tf`| `omni_machine_extensions` — the cluster-wide base set, narrowed for the GPU nodes |

## How it runs (CI)

`.github/workflows/terraform.yaml` targets `runs-on: homelab` — the ARC runner in
`infrastructure/arc-systems/actions-runner-controller/app/`. The runner pod:

- gets `OMNI_ENDPOINT` + `OMNI_SERVICE_ACCOUNT_KEY` via `envFrom` the `omni-terraform`
  secret (provider auth — no GitHub secrets needed);
- runs as the `terraform` ServiceAccount with `KUBE_IN_CLUSTER_CONFIG=true`, so the
  **Kubernetes state backend** reads/writes its state Secret in-cluster (RBAC in
  `terraform-rbac.yaml`). No state credentials to manage.

PR → `fmt`/`validate`/`plan`. Merge to `main` → `apply`.

ARC is selected by `clusters/homelab/infra/kustomization.yaml`. Check that the
runner is online before you depend on this workflow:

```bash
kubectl -n arc-runners get pods
```

## Setup

### State backend

State lives in a Secret (`tfstate-default-omni-homelab`) in the `arc-runners`
namespace, with a Lease (`lock-omni-homelab`) for locking. Terraform creates
both. The runner reaches them through the `terraform` ServiceAccount
(`terraform-rbac.yaml`).

### Runner secrets

The two files under
`infrastructure/arc-systems/actions-runner-controller/app/` are already
SOPS-encrypted:

```bash
sops infrastructure/arc-systems/actions-runner-controller/app/github-config.sops.yaml
sops infrastructure/arc-systems/actions-runner-controller/app/omni-terraform.sops.yaml
```

Editing them needs the age key, `.agekey` at the repo root.

- **github-config** — a `github_token` PAT (classic, `repo` scope) that registers the
  runner (a GitHub App with repo Administration r/w + Actions read also works).
- **omni-terraform** — a dedicated Omni service account:
  `omnictl serviceaccount create --role Admin terraform`. Omni caps its key at
  a year; `.github/workflows/omni-service-account-renewal.yaml` renews it on
  the 1st of each month and merges the re-encrypted secret itself, so it never
  expires. Run that workflow by hand (`workflow_dispatch`) to renew now.

### Check ARC

Confirm that the controller and the runner scale set reconcile, then check the
repository's Settings → Actions → Runners:

```bash
flux get helmreleases -A
kubectl -n arc-systems get pods
kubectl -n arc-runners get pods
```

## Day-2

To change machine assignments, versions, or patches, open a PR, review the
`plan`, and merge. CI applies it. Keep `cluster-template.yaml` in step.

- **Change one version at a time.** Omni rejects an update that moves
  `talos_version` and `k8s_version` together, and the apply fails. Bump Talos,
  wait for every node, then bump Kubernetes; Omni itself goes first. See
  [Upgrades](https://github.com/isaiah-harville/homelab/blob/main/docs/operations/upgrades.md).
- **Removing a machine also removes its patches.** Omni deletes them with the
  assignment, so adding the machine back plans to create them again. The
  `depends_on` in `cluster.tf` creates them first, so the machine never boots
  without its disk settings or its pinned name.
- **Treat any planned replacement as a stop sign.** Replacing an
  `omni_machine_set_node` removes that machine from its machine set. Reference
  machine sets by `omni_machine_set.<name>.id`, not `.name`. `.name` holds only
  the short name (`control-planes`), so it plans a replacement of every node. `scripts/policy_omni.py` rejects `.name`.

### If state is lost

Omni is the source of truth, so nothing is destroyed. Import the live cluster
into a fresh state. Locally, the backend uses your kubeconfig and the provider
needs the Omni environment:

```bash
cd terraform/omni
export OMNI_ENDPOINT=https://omni.int.harville.dev/
export OMNI_SERVICE_ACCOUNT_KEY=<omni service account key>
export KUBE_CONFIG_PATH=$HOME/.kube/config
terraform init

terraform import omni_cluster.homelab homelab
omnictl get machinesets
omnictl get machinesetnodes
omnictl get configpatches
```

Import each machine set, machine, and config patch at its Terraform address,
using the IDs `omnictl` lists. Run `terraform plan` until it reports
**no changes**. Change the HCL to match the cluster, never the other way round.
Let CI apply only once the plan is clean.

If the patch `data` differs after import, the live patches drifted from the
repo files. Run `omnictl cluster template sync -f talos/omni/cluster-template.yaml`
once to push them again (comment-only changes don't touch nodes), then plan
again.

The Kubernetes backend locks through a Lease, and the workflow's concurrency
group serializes CI runs. Don't run a local apply while CI is applying.
