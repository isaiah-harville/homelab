# hatch

[hatch](https://github.com/Harville-Labs/hatch) gives agents and people SSH
workspaces that sleep when idle and wake on connect. Each workspace is an
[agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox) `Sandbox`
running in a Kata microVM. The chart isn't published yet, so Flux installs it
from the hatch repository's `main` branch.

| Piece | Where |
| --- | --- |
| agent-sandbox v1.0.14 with extensions | `infrastructure/agent-sandbox-system/agent-sandbox/` (vendored release manifest) |
| Kata RuntimeClass `kata` | `infrastructure/kube-system/kata/` and the Talos extension (see `talos/README.md`) |
| Chart source | `apps/hatch/hatch/app/gitrepository.yaml`, `Harville-Labs/hatch` at `main` |
| Release and values | `apps/hatch/hatch/app/helmrelease.yaml` |
| SSH keys | `apps/hatch/hatch/app/hatch-keys.sops.yaml` |
| SSH route | `apps/hatch/hatch/app/ingressroutetcp.yaml`, entrypoint `ssh` on traefik-internal |
| Users | `apps/hatch/hatch-users/app/`, applied after the chart installs the `User` CRD |
| OAuth client | `apps/authentik/authentik/app/hatch-blueprint.yaml`, secret `hatch-oidc.sops.yaml` |

The `hatch` namespace enforces Pod Security `privileged`, because Docker
workspaces run a privileged `dockerd` and image builds run unconfined. The
chart's admission policies decide which pods there may do that, and Kata keeps
that privilege inside the pod's VM.

## Open gap: no NetworkPolicy enforcement

flannel doesn't enforce NetworkPolicy, so the chart's `hatch-workspaces` policy
does nothing yet. Until Cilium lands (#150, waiting on Talos 1.15.0), a
workspace can reach the Kubernetes API, every Service and pod, the nodes, and
the LAN. Treat hatch as single-user until then: only the owner gets a `User`.

## Reaching it

**SSH** on the LAN and the tailnet: `hatch.int.harville.dev`, port `2222`.
traefik-internal's LoadBalancer `10.1.10.251` carries a TCP entrypoint on 2222
that passes connections to the gateway Service. The tailnet's subnet route to
`10.1.10.251/32` covers it. LAN DNS answers `*.int.harville.dev` with
`10.1.10.251`. Public DNS doesn't (NXDOMAIN on 2026-12-12), so a tailnet device
off the LAN needs an `A` record `hatch.int.harville.dev` (or
`*.int.harville.dev`) to `10.1.10.251`, DNS only, in Cloudflare.

Pin the gateway's host key once:

```bash
export SOPS_AGE_KEY_FILE=~/Projects/homelab/.agekey
echo "[hatch.int.harville.dev]:2222 $(sops -d --extract '["data"]["ssh_host_ed25519_key.pub"]' \
  apps/hatch/hatch/app/hatch-keys.sops.yaml | base64 -d)" >> ~/.ssh/known_hosts
ssh -p 2222 <workspace>@hatch.int.harville.dev
```

`--extract` reads the first document of the file, which is
`hatch-gateway-keys`.

**MCP over HTTPS** at `https://hatch.harville.dev/mcp`, on traefik-public. The
Ingress routes only `/mcp` and `/.well-known/oauth-protected-resource*` to the
API. There's no ForwardAuth: clients send a bearer token from Authentik, and
hatch checks it against issuer `https://auth.harville.dev/application/o/hatch/`
and audience `hatch`.

## First sign-in: fill in the subject

`spec.oidc.subject` in `apps/hatch/hatch-users/app/user-isaiah.yaml` is `TODO`
until the owner signs in once. Then:

1. Add the account to the **Hatch Users** group in Authentik, or rely on
   **authentik Admins**, which is bound too.
2. Connect any MCP client below. The first request gets `401`, because no
   `User` maps the token yet.
3. In Authentik, open **Directory > Users > the account** and copy its UUID.
   The provider uses `sub_mode: user_uuid`, so that is the token's `sub`.
4. Put it in `subject`, commit, and let Flux reconcile `hatch-users`.

## MCP clients

Authentik has no open dynamic client registration: its DCR needs an
authenticated request and creates a new provider, with its own client ID and
issuer, per client, and hatch accepts one issuer and one audience. So every
client uses the one confidential client, `hatch`, with its secret:

```bash
sops -d --extract '["stringData"]["client-secret"]' apps/authentik/authentik/app/hatch-oidc.sops.yaml
```

Authentik serves RFC 8414 metadata at
`https://auth.harville.dev/.well-known/oauth-authorization-server/application/o/hatch/`
and OIDC discovery at the issuer, so clients find the endpoints from the
protected resource metadata. It doesn't return RFC 9207's `iss` parameter, so
ChatGPT and Codex use their per-connector callback forms.

| Client | Callback the provider allows | Where the client ID and secret go |
| --- | --- | --- |
| claude.ai (web, desktop, mobile) | `https://claude.ai/api/mcp/auth_callback` | Custom connector, advanced settings |
| ChatGPT developer mode | `https://chatgpt.com/connector/oauth/<id>` (or `connector_platform_oauth_redirect`) | Connector, Authentication, advanced settings |
| Claude Code | `http://localhost:<port>/callback` (also `127.0.0.1`) | `claude mcp add --transport http --client-id hatch --client-secret hatch https://hatch.harville.dev/mcp`; it prompts for the secret |
| Codex CLI | `http://127.0.0.1:<port>/callback[/<id>]` | `codex mcp add hatch --url https://hatch.harville.dev/mcp --oauth-client-id hatch --oauth-client-secret ...`, then `codex mcp login hatch` |
| VS Code | `http://127.0.0.1:<port>/`, `https://vscode.dev/redirect` | `"oauth": {"clientId": "hatch"}` in `mcp.json`; it prompts for the secret |
| Cursor, Grok Build | `http://localhost:8787/callback`, `https://www.cursor.com/agents/mcp/oauth/callback` | `"auth": {"CLIENT_ID": "hatch", "CLIENT_SECRET": "..."}` |
| OpenCode | `http://127.0.0.1:<port>/callback` | `oauth.client_id` and `oauth.client_secret` in `opencode.json` |
| Goose | `http://127.0.0.1:<port>/oauth_callback` | Extension `client_id` and `client_secret_key` |
| Cline | `http://127.0.0.1:{1456,1457,1458}/mcp/oauth/callback` | The server's OAuth client settings |
| Antigravity | `https://antigravity.google/oauth-callback`, `https://antigravity.google.com/oauth/callback` | `"oauth": {"clientId", "clientSecret"}` in `mcp_config.json` |

The loopback callbacks are two regexes limited to `http://localhost` and
`http://127.0.0.1` on any port. None of these clients was driven against this
deployment; the table comes from each client's docs and source.

A CLI keeps the client secret on the laptop it runs on. A second, public PKCE
client for CLIs would need hatch to accept more than one audience.

## Provider keys for workspaces

Agents in a workspace read credentials from the Secret `hatch-env-<user>`, one
environment variable per key, if it exists. None is committed. To add the
owner's, write it beside the chart and encrypt it before committing:

```bash
cat > apps/hatch/hatch/app/hatch-env-isaiah.sops.yaml <<'YAML'
apiVersion: v1
kind: Secret
metadata:
  name: hatch-env-isaiah
  namespace: hatch
type: Opaque
stringData:
  ANTHROPIC_API_KEY: <key>
  GH_TOKEN: <token>
YAML
sops --encrypt --in-place apps/hatch/hatch/app/hatch-env-isaiah.sops.yaml
```

Then list it in `apps/hatch/hatch/app/kustomization.yaml`. Edit it later with
`sops apps/hatch/hatch/app/hatch-env-isaiah.sops.yaml`. New SSH sessions see a
change within about a minute.

## Images

The gateway, API and workspace images are `ghcr.io/harville-labs/hatch/*:latest`
with `pullPolicy: Always`, so a restarted pod runs the newest build of `main`. The
chart itself follows `main` too (`reconcileStrategy: Revision`).

The `desktop` package is private on ghcr (anonymous pulls get 403). Desktops
are off unless an agent asks for one with `"desktop": true`, and such a
workspace won't start until the package is made public in the Harville-Labs
organization's package settings.

## Sizes and quota

Workers have 8 GB and the control planes 16 to 64 GB. `large` (4 CPU, 8Gi)
fits only on the 16 GB and 64 GB nodes. Kata adds 250m CPU and 130Mi per pod.
CPU requests are a quarter of the limit, and memory requests equal the limit,
as hatch recommends. The owner's quota is 4 workspaces, 8 CPU, 16Gi and 60Gi of
volumes; Longhorn keeps 3 replicas, so 60Gi uses up to 180Gi of disk.

## Monitoring

The chart's PodMonitor and PrometheusRule carry `release:
kube-prometheus-stack`, and its dashboard ConfigMap carries
`grafana_dashboard: "1"`, which Grafana's sidecar loads from every namespace.
