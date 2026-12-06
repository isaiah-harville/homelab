# Claude Code

A `claude remote-control` server runs as the `claude-code` StatefulSet in the
`agent-sandbox` namespace, so you can keep coding from the Claude app or
claude.ai/code while your workstation is off. Sessions show up under the name
`homelab`. It works on a Pro or Max plan.

It runs the repo's `mono` devcontainer image (`.devcontainer/`), which has
git, gh, Node, uv, Go, Rust, Terraform, kubectl, helm, talosctl, SOPS and
age. Its home directory, `/home/vscode`, is a 20Gi Longhorn volume holding the
logins, MCP config and workspace (`~/work`), so they survive restarts.

## First run

Remote Control needs a claude.ai login. A `claude setup-token` token or an API
key can't start Remote Control sessions.

1. Log in to Claude. The command prints a URL; open it, approve, and paste the
   code back.

   ```bash
   kubectl -n agent-sandbox exec -it claude-code-0 -- claude auth login
   ```

2. Attach to the server and answer its first-run questions: trust `~/work`
   and enable Remote Control. Then press `Ctrl-C`. The server restarts and
   starts without asking from then on.

   ```bash
   kubectl -n agent-sandbox attach -it claude-code-0
   ```

3. Log in to GitHub so sessions can clone and push.

   ```bash
   kubectl -n agent-sandbox exec -it claude-code-0 -- bash -lc 'gh auth login && gh auth setup-git'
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

## Network

The `internet-only` NetworkPolicy admits no inbound traffic and allows DNS
and public addresses out. `claude-code-cluster` adds the Flux MCP and the
Kubernetes API. Neither is enforced until NetworkPolicy enforcement is on (see
`docs/decisions/network-policy-enforcement.md`).

## Upgrading

The image tracks `mono`. Rebuilding it (a change under `.devcontainer/` on
`main`) picks up the latest Claude Code; delete the pod to pull it.
