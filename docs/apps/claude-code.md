# Claude Code

A `claude remote-control` server runs as the `claude-code` StatefulSet in the
`claude-code` namespace, so you can keep coding from the Claude app or
claude.ai/code while your workstation is off. Claude runs its commands inside
the pod, so its files, tools and Docker containers stay there between
sessions. The server shows up under the pod's name, `claude-code-0`. It works on a
Pro or Max plan.

The pod runs in a Kata Containers microVM. Every node has the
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

The pod marks onboarding done and trusts `~/work` on every start, and logs
`gh` and `git` in from the `claude-code-github` Secret when it exists. Two
things are left to you.

1. **Log in to Claude, once.** Remote Control needs a claude.ai login; a
   `claude setup-token` token or an API key can't start it. The login is
   stored on the volume and refreshes itself, so you repeat this only if it
   expires or the volume is lost. The command prints a URL; open it, approve,
   and paste the code back.

   ```bash
   kubectl -n claude-code exec -it claude-code-0 -c claude-code -- claude auth login
   ```

   If the server then asks `Enable Remote Control? (y/n)`, answer it once with
   `kubectl -n claude-code attach -it claude-code-0 -c claude-code`, then
   `Ctrl-C`.

2. **Give it a GitHub token, once.** Create a fine-grained personal access
   token for the repositories it should work on, with Contents and Pull
   requests set to read and write. Then, from the repository root:

   ```bash
   read -rs GH_TOKEN
   kubectl create secret generic claude-code-github -n claude-code \
     --from-literal=token="$GH_TOKEN" --dry-run=client -o yaml \
     > apps/claude-code/claude-code/app/github.sops.yaml
   unset GH_TOKEN
   sops --encrypt --in-place apps/claude-code/claude-code/app/github.sops.yaml
   ```

   Add `github.sops.yaml` to `apps/claude-code/claude-code/app/kustomization.yaml`
   and merge. Reloader restarts the pod when the Secret changes, so rotate the
   token the same way before it expires.

## MCP servers

The pod registers the in-cluster Flux MCP (`flux`, read-only) at user scope on
start. Connectors from your claude.ai account load too, because the pod is
logged in with your subscription. Add more with
`claude mcp add --scope user ...` in an exec shell; they persist on the volume.

## What it can do

- Read every Kubernetes resource except Secrets (`view` ClusterRole). Changes
  go through Git and Flux, as from the workstation.
- Push to GitHub with the fine-grained token in `claude-code-github`.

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
