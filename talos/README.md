# Talos cluster (via Omni)

Machine image + Omni cluster template for the homelab cluster. The management
plane (Omni) is set up first — see
[`../omni-server/README.md`](../omni-server/README.md).

## Layout

```
image/schematic.yaml        Image Factory schematic (Longhorn extensions)
omni/cluster-template.yaml   Omni cluster definition + version pins
omni/patches/                Talos machine-config patches
  install-*.yaml               per-machine OS disk selectors
  allow-scheduling.yaml        run workloads on control-plane nodes
  controlplane-vip.yaml        floating Kubernetes API VIP
  kubernetes-oidc.yaml         trust Authentik OIDC tokens for Kubernetes RBAC
  hostname-*.yaml              keep a reinstalled machine's node name
  longhorn-disk.yaml           dedicated Longhorn disk (UserVolumeConfig) + mount
  longhorn-root-disk.yaml      mount Longhorn path on a shared system disk
  longhorn-storage-node.yaml   label nodes eligible for Longhorn disk creation
  nvidia-gpu.yaml              load the NVIDIA kernel modules on GPU machines
  flannel-network-policies.yaml  enforce NetworkPolicy (see docs/operations/network-policy.md)
  otbr-host.yaml               label and configure the Thread border router node
```

## Bring-up

### 1. Build the installer image

```bash
curl -X POST --data-binary @image/schematic.yaml \
  https://factory.talos.dev/schematics
# → returns a schematic id; build the matching ISO/metal image, e.g.:
#   https://factory.talos.dev/image/<id>/<talos-version>/metal-amd64.iso
```

Extensions are applied through Terraform, like the rest of the machine layer:
`omni_machine_extensions` in `../terraform/omni/extensions.tf` sets a
cluster-wide base list and narrows it per machine for the GPU nodes. Omni
reconciles a change as an upgrade, so the machine reboots onto a schematic
carrying them and later Talos upgrades keep them.

`omni/cluster-template.yaml` repeats the same list per machine for the manual
fallback path; keep the two in step.

Every node carries `siderolabs/kata-containers`, which registers the `kata`
(Cloud Hypervisor) and `kata-qemu` containerd handlers. Its containerd part sets
`privileged_without_host_devices = true`, so a privileged container in a Kata
pod is root in the pod's VM and gets none of the node's devices. The `kata`
RuntimeClass is in `../infrastructure/kube-system/kata/`. Kata needs `/dev/kvm`:
every node's CPU reports `VMX` (Node Feature Discovery label
`feature.node.kubernetes.io/cpu-cpuid.VMX`), and VT-x must also be on in the
firmware. Check a node with:

```bash
talosctl -n <node> ls /dev/kvm
talosctl -n <node> read /etc/cri/conf.d/10-kata-containers.part
talosctl -n <node> get extensions | grep kata
```

### 2. Boot each node → it enrolls in Omni

Boot each node from the image (USB/ISO/PXE). With SideroLink configured
(`../omni-server`), each dials home over WireGuard and appears in Omni.

```bash
omnictl get machines        # copy the UUIDs
```

### 3. Confirm machine assignments and disks

- Confirm the enrolled UUIDs match `omni/cluster-template.yaml`.
- Inspect each machine's disks in Omni or with `talosctl get disks`.
- Verify its selected `install-*.yaml` patch targets the intended OS disk.
- Apply both `longhorn-disk.yaml` and `longhorn-storage-node.yaml` only to machines
  with a dedicated spare disk.
- On an intentionally selected single-disk storage node, apply
  `longhorn-root-disk.yaml` and `longhorn-storage-node.yaml` instead. Longhorn's
  reserved-space setting protects capacity needed by Talos and workloads.
- Apply `nvidia-gpu.yaml` — plus the two NVIDIA extensions — only to machines
  with a discrete NVIDIA GPU (see "GPU nodes" below). The patch only modprobes
  the modules; without the extensions that ship them it does nothing.
- Keep the same UUIDs and patch mapping in `../terraform/omni/locals.tf`.
- A reinstalled machine gets a new generated name, but Longhorn records which
  node holds each replica by name. To reinstall a machine that keeps its
  Longhorn disk, first pin its old name in `pinned_hostnames` there.

### 4. Create or update the cluster

```bash
omnictl cluster template validate -f omni/cluster-template.yaml
omnictl cluster template sync     -f omni/cluster-template.yaml
```

Omni provisions etcd, brings up the Kubernetes API VIP, and starts Kubernetes.
The template is the manual fallback for `terraform/omni/`; do not make machine
assignment changes through both paths independently.

### 5. Pull kubeconfig + sanity-check

```bash
omnictl kubeconfig --cluster homelab
kubectl get nodes                       # all expected nodes Ready
kubectl get pods -A                      # core components healthy
kubectl cluster-info                     # API responds
```

### 6. Bootstrap Flux and restore SOPS

Flux runs under the Flux Operator, which reconciles
`clusters/homelab/flux-system/flux-instance.yaml`. On a fresh cluster, run this
from the repo root:

```bash
helm install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
	-n flux-system --create-namespace
flux create secret git flux-system -n flux-system \
	--url=ssh://git@github.com/isaiah-harville/homelab
kubectl -n flux-system create secret generic sops-age \
	--from-file=age.agekey=.agekey
kubectl apply -f clusters/homelab/flux-system/flux-instance.yaml
```

Add the public key that `flux create secret git` prints as a read-only deploy
key on the GitHub repository.

The age identity must match the recipient in `../.sops.yaml`. Its working copy is
`.agekey` at the repo root, which is gitignored. Restore it before the `infra`
and `apps` Kustomizations reconcile, and keep an encrypted copy outside the
cluster.

```bash
flux reconcile source git flux-system -n flux-system
flux get kustomizations -A
```

## Day-2

Talos + k8s upgrades are driven from Omni (rolling, one node at a time), which
owns node lifecycle and health. Bump `talos_version` and `k8s_version` in
separate changes (Omni rejects both at once), after Omni itself; the order and
checks are in [Upgrades](https://github.com/isaiah-harville/homelab/blob/main/docs/operations/upgrades.md). To add a node: boot it off the image, add its
UUID to the template, update `terraform/omni/locals.tf`, and apply through the
chosen control path.

## GPU nodes

Two machines have a discrete NVIDIA GPU:

| Machine UUID | Node | GPU |
| --- | --- | --- |
| `4c4c4544-0030-5910-805a-c6c04f503133` | talos-h5j-x2r | Quadro T1000 Mobile (Turing) |
| `4c4c4544-0039-4210-8046-b8c04f314a33` | talos-6t5-q1d | RTX A2000 Mobile (Ampere) |

Re-check after any hardware change:

```bash
talosctl get pcidevices | grep -i nvidia
```

Talos is immutable, so the driver cannot be compiled on the node. Each GPU
machine instead gets:

- `siderolabs/nonfree-kmod-nvidia-production` — proprietary kernel modules,
  built per Talos release (`<driver>-<talos-version>`).
- `siderolabs/nvidia-container-toolkit-production` — the container runtime
  bits, versioned `<driver>-<toolkit-version>`.
- `patches/nvidia-gpu.yaml` — loads the modules at boot.

Both extensions must be bumped together, and both are pinned to the Talos
version: **upgrading Talos requires a matching extension set**, or the modules
fail to load. The `-lts` variants are the fallback if the production driver
branch ever drops one of these GPUs.

Kubernetes doesn't schedule GPU work. The NVIDIA GPU operator isn't installed
(`infrastructure/gpu-operator/` holds only its namespace), so nodes advertise
no `nvidia.com/gpu`. To schedule GPU work, install the operator there with its
driver and toolkit containers disabled. Its Node Feature Discovery labels the
GPU machines, and it creates the `nvidia` RuntimeClass.

Verify the driver:

```bash
talosctl -n <gpu-node-ip> read /proc/driver/nvidia/version
```
