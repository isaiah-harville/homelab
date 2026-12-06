# Claude Code

A `claude remote-control` server runs as the `claude-code` StatefulSet in the
`agent-sandbox` namespace. Sessions on it show up in the Claude app and at
claude.ai/code under the name `homelab`. It works on a Pro or Max plan.

Its home directory, `/home/node`, is a 20Gi Longhorn volume. It holds the
login (`~/.claude/.credentials.json`), the trust decision (`~/.claude.json`),
the Claude Code install, and the workspace (`~/work`).

## First run

Remote Control needs a claude.ai login. A `claude setup-token` token or an API
key can't start Remote Control sessions.

1. Log in. The command prints a URL; open it, approve, and paste the code back.

   ```bash
   kubectl -n agent-sandbox exec -it claude-code-0 -- claude auth login
   ```

2. Attach to the server and answer its first-run questions: trust `~/work`
   and enable Remote Control. Then press `Ctrl-C`. The server restarts and
   starts without asking from then on.

   ```bash
   kubectl -n agent-sandbox attach -it claude-code-0
   ```

Both answers persist on the volume, so restarts need neither step. When the
login expires, sessions disconnect until you repeat step 1.

## What it can reach

The `internet-only` NetworkPolicy admits no inbound traffic and allows only DNS
and public addresses out: no LAN, nodes, or in-cluster Services. It takes
effect once NetworkPolicy enforcement is on (see
`docs/decisions/network-policy-enforcement.md`). Until then the pod can reach
everything on the network.

The pod has no Kubernetes API token and no GitHub credentials. Sessions run in
the `default` permission mode, so the app asks you to approve tool calls.

## Upgrading

Change `CLAUDE_CODE_VERSION` in
`infrastructure/agent-sandbox/agent-sandbox/app/claude-code.yaml`. The pod
installs that version into its home directory on start.
