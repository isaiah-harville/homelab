# Network policy

The cluster runs Talos's default CNI, Flannel, which doesn't enforce
NetworkPolicy on its own. Talos adds
[kube-network-policies](https://github.com/kubernetes-sigs/kube-network-policies)
as a sidecar in the Flannel DaemonSet, and that sidecar enforces every
NetworkPolicy in the cluster: the ones in this repository, in Helm charts, and
in app repositories.

## Where it is turned on

The cluster-wide Talos patch
`talos/omni/patches/flannel-network-policies.yaml` sets
`cluster.network.cni.flannel.kubeNetworkPoliciesEnabled: true`. Terraform
applies it, and `talos/omni/cluster-template.yaml` lists it too. It uses the
v1alpha1 field because Talos rejects a separate `KubeFlannelCNIConfig` document
next to the `cluster.network` section that Omni generates. That field takes no
arguments, so the enforcer's metrics server listens on `:9080` on every node
address.

Talos 1.15 or later is required. It ships kube-network-policies v1.1.3. The
v1.1.2 in Talos 1.14 drops node-initiated connections.

## How it behaves

- The enforcer uses nftables and NFQUEUE, and inspects only pods that a policy
  selects.
- It runs in strict mode: a policy change also drops established connections
  that the new policy denies.
- It fails open. If the sidecar is down on a node, that node's traffic passes
  unchecked.
- Turning it on or off restarts the Flannel DaemonSet on every node.

## Writing a policy

A policy must allow every flow its pods depend on:

- Traefik to the backends
- kubelet probes from node addresses
- Prometheus scrapes from `monitoring`
- DNS, when the policy restricts egress
- webhook calls from the API server

## Why not Cilium

Cilium would replace Flannel and enforce policy itself, but it means swapping
the CNI on a running cluster. Talos documents and tests kube-network-policies
with Flannel, so it is the smaller change. If the cluster moves to Cilium,
remove this patch.
