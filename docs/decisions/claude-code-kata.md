# Claude Code workstation in a Kata microVM

Status: accepted

## Context

The `claude-code` pod is an always-on Claude Code server driven from the
Claude app while the workstation is off. Agents need a Docker daemon to build
and run containers. dockerd needs `privileged: true`, which in an ordinary pod
is root on the node, and every namespace except a few infrastructure ones
enforces Pod Security baseline.

Options considered:

- **Docker Sandboxes (`sbx`).** microVMs with a private Docker daemon, but
  supported only on macOS, Windows 11 and Ubuntu 24.04+. It doesn't run on
  Talos or in Kubernetes, and needs a Docker account login.
- **Kata Containers.** Talos ships it as the `siderolabs/kata-containers`
  extension. Its containerd config sets `privileged_without_host_devices`, so
  a privileged container is root inside the pod's VM and gets no host devices.
- **gVisor.** dockerd runs only with extra capabilities and without iptables,
  which breaks published ports.
- **Sysbox.** No support for Talos or Kubernetes 1.37.
- **Rootless Docker or BuildKit with user namespaces.** Builds may work under
  baseline, but `docker run` does not.

## Decision

Run `claude-code` in the `kata` RuntimeClass (Cloud Hypervisor) with a
privileged `dockerd` sidecar, in its own `claude-code` namespace. That
namespace enforces Pod Security `privileged`, and a ValidatingAdmissionPolicy
rejects any pod there that isn't Kata or that asks for the host network, host
PID namespace, or hostPath volumes. Every node gets the Kata extension, so
the pod can run anywhere.

## Consequences

- `claude-code` joins the namespaces allowed privileged pods. The admission
  policy, not Pod Security, keeps that from reaching the node.
- Each Kata pod pays about 250m CPU and 130Mi of VM overhead. The pod's
  limits (6Gi in total) are sized to fit the 8GB worker nodes.
- Adding the extension changes every node's Talos image, so Omni reboots all
  five, one at a time.
- Docker storage is an emptyDir inside the VM and is lost on restart.
