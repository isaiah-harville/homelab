# Claude Code

A `claude remote-control` server runs as the `claude-code` StatefulSet in the
`claude-code` namespace, so you can keep coding from the Claude app or
claude.ai/code while your workstation is off. Sessions show up under the name
`homelab`. It works on a Pro or Max plan.

The pod runs in a Kata Containers microVM on one of the two nodes with the
`siderolabs/kata-containers` Talos extension. It has two containers:

- `claude-code` runs the repo's `mono` devcontainer image (`.devcontainer/`)
  as uid 1000. It has git, gh, Node, uv, Go, Rust, Terraform, kubectl, helm,
  talosctl, SOPS, age and the docker CLI.
- `dockerd` is a privileged Docker daemon. `DOCKER_HOST` points the CLI at its
  socket, so `docker build`, `docker run` and `docker compose` work. Privileged
  here means root inside the microVM, not on the node.

`/home/vscode` is a 20Gi Longhorn volume holding the logins, MCP config and
workspace (`~/work`). Docker's images and containers live in an emptyDir and
are lost when the pod restarts.

## First run

Remote Control needs a claude.ai login. A `claude setup-token` token or an API
key can't start Remote Control sessions.

1. Log in to Claude. The command prints a URL; open it, approve, and paste the
   code back.

   ```bash
   kubectl -n claude-code exec -it claude-code-0 -c claude-code -- claude auth login
   ```

2. Attach to the server and answer its first-run questions: trust `~/work`
   and enable Remote Control. Then press `Ctrl-C`. The server restarts and
   starts without asking from then on.

   ```bash
   kubectl -n claude-code attach -it claude-code-0 -c claude-code
   ```

3. Log in to GitHub so sessions can clone and push.

   ```bash
   kubectl -n claude-code exec -it claude-code-0 -c claude-code -- bash -lc 'gh auth login && gh auth setup-git'
   ```

When a login expires, sessions disconnect until you repeat its step.

## MCP servers

The pod registers the in-cluster Flux MCP (`flux`, read-only) at user scope on
start. Connectors from your claude.ai account load too, because the pod is
logged in with your subscription. Add more with
`claude mcp add --scope user ...` in an exec shell; they persist on the volume.

## What it can do

- Read every Kubernetes resource except Secrets (`view` ClusterRole). Changes
  go through Git and Flux, as from the workstation.
- Start throwaway Jobs in `agent-sandbox` with `scripts/sandbox`, which uses
  the pod's own ServiceAccount when it runs in the cluster.
- Push to GitHub as you, with what `gh auth login` granted.

Sessions run in the `default` permission mode, so the app asks you to approve
tool calls.

## Guardrails

- The namespace enforces Pod Security `privileged` so dockerd can run. The
  `claude-code-kata-only` ValidatingAdmissionPolicy rejects any pod there that
  doesn't use the `kata` RuntimeClass, or that uses the host network, host PID
  namespace, or hostPath volumes. See
  `docs/decisions/claude-code-kata.md`.
- The `claude-code` NetworkPolicy admits no inbound traffic. Out, it allows
  DNS, public addresses, the Flux MCP and the Kubernetes API. It is enforced
  once NetworkPolicy enforcement is on (see
  `docs/decisions/network-policy-enforcement.md`).

## Upgrading

The image tracks `mono:latest`, which rebuilds every Monday with the newest
tools and Claude Code. Delete the pod to pull it.
