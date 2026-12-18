# NetworkPolicy enforcement on Flannel

Status: proposed

## Context

The cluster runs Talos's default CNI, Flannel, with kube-proxy in nftables
mode. Flannel does not enforce NetworkPolicy. The cluster holds 43 policies
from this repository, Helm charts and app repositories. None of them has ever
blocked traffic: a pod in `default` reaches SeaweedFS S3 on port 8333 even
though `seaweedfs-ingress` only admits listed namespaces.

Options considered:

- **kube-network-policies through Talos.** Talos 1.14 adds it as a sidecar in
  the Flannel DaemonSet when `kubeNetworkPoliciesEnabled` is true in the Flannel
  config. Sidero documents and tests it. It uses nftables and NFQUEUE and only
  inspects pods that a policy selects.
- **kube-router in firewall-only mode.** Maintained, but Talos documents it
  only as a Flannel replacement, and it has no official Helm chart.
- **Canal (Calico policy on Flannel).** The repository was archived in
  October 2025 and its manifest ships its own Flannel.
- **Cilium chained on Flannel.** Works, but costs about 180MB per node and has
  no Talos documentation.
- **Replace Flannel with Cilium.** The long-term option, but it means
  replacing the CNI on a running cluster.

## Decision

Enable kube-network-policies with the cluster-wide Talos patch
`talos/omni/patches/flannel-network-policies.yaml`, applied by Terraform.

## Consequences

- Every existing policy takes effect at once. Before this merges, each policy
  must allow the flows its pods depend on: Traefik to backends, kubelet probes
  from node IPs, Prometheus scrapes, DNS when the policy restricts egress, and
  webhook calls from the API server.
- The enforcer defaults to strict mode, so a policy change also drops
  established connections that the new policy denies.
- The enforcer fails open. If its sidecar is down, traffic passes unchecked.
- It needs Talos 1.15, which ships kube-network-policies v1.1.3. v1.1.2, in
  Talos 1.14, drops node-initiated connections.
- The patch uses the v1alpha1 field
  `cluster.network.cni.flannel.kubeNetworkPoliciesEnabled`. Talos rejects the
  `KubeFlannelCNIConfig` document next to the `cluster.network` that Omni
  generates. The v1alpha1 field takes no args, so the enforcer's metrics
  server listens on `:9080` on every node address.
- Flannel's DaemonSet restarts on every node when the change rolls out.
- Revisit if the cluster moves to Cilium, which would replace this enforcer.
