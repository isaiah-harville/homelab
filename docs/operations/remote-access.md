# Remote access (Tailscale)

Friends and the homelab SRE bot reach the cluster over a Tailscale tailnet. They
get two things, and nothing else on the LAN:

- **The Kubernetes API** through the Tailscale operator's API server proxy,
  device `homelab-k8s`. The proxy runs in auth mode: it identifies each caller
  by their tailnet identity and impersonates the Kubernetes groups that the
  tailnet policy grants them. Nobody holds a kubeconfig token.
- **Internal web apps** (`*.int.harville.dev`) through the `homelab-ingress`
  subnet router, which advertises only `10.1.10.251/32`, the traefik-internal
  LoadBalancer. LAN DNS resolves `*.int.harville.dev` to that address, but
  public DNS doesn't, so a device off the LAN needs a resolver that does: a
  Tailscale split-DNS entry for `int.harville.dev`, or a DNS-only Cloudflare
  record. Most apps sit behind Authentik ForwardAuth, so a friend also needs an
  Authentik account in the right group. The route is to the whole ingress,
  though, and some hosts have no ForwardAuth: `homepage` and `grafana` are
  open to every tailnet member (Grafana read-only), `s3` needs access keys, and
  `mlflow` and `headlamp` sign in through their own OIDC.

Omni is not involved. Its sign-in is the Dex break-glass login and it is not
exposed on the tailnet.

## Manifests

| Path | What |
| --- | --- |
| `infrastructure/tailscale/tailscale-operator/app/helmrelease.yaml` | Operator, API server proxy on (`apiServerProxyConfig.mode: "true"`) |
| `infrastructure/tailscale/tailscale-operator/app/operator-oauth.sops.yaml` | OAuth client the operator uses to create its devices |
| `infrastructure/tailscale/tailscale-operator/app/rbac.yaml` | What each impersonated group may do |
| `infrastructure/tailscale/tailscale-connector/app/connector.yaml` | Subnet router for traefik-internal |

The `tailscale` namespace is `privileged`: the Connector's proxy pod sets
sysctls and needs `NET_ADMIN` for kernel-mode routing.
It has no Reloader label, because each proxy rewrites its own state Secret
every few seconds. After rotating `operator-oauth`, restart the operator
yourself: `kubectl -n tailscale rollout restart deploy/operator`.

## Access levels

| Kubernetes group | Who | Rights |
| --- | --- | --- |
| `tailnet:admins` | The tailnet owner | `cluster-admin` |
| `tailnet:viewers` | `group:k8s-viewers` | `view` in every namespace, plus read on nodes, namespaces, PVs and StorageClasses |
| `tailnet:sre` | `tag:sre-bot` | Viewer rights, pod eviction in workload namespaces, read-only CloudNativePG, and the Prometheus proxy in `monitoring` |

`view` excludes Secrets but includes ConfigMaps, pod specs (and their plain
environment values) and pod logs. Treat viewers as trusted with that.

There is no cluster-wide edit group. The built-in `edit` role
reads Secrets, including `flux-system/sops-age`, which decrypts every secret in
this public repository. To let a friend change things, give them a namespace of
their own and a `RoleBinding` to `edit` for a group such as `tailnet:<friend>`.

The SRE bot can restart a pod by evicting it, which respects
PodDisruptionBudgets. `pods/eviction` (`create`) is a Role and RoleBinding
named `tailnet-sre-pod-eviction` in each workload namespace: every namespace
under `apps/`, plus `monitoring` and `arc-runners`. It is not on the
`tailnet-sre` ClusterRole, so a ClusterRoleBinding cannot make it
cluster-wide. Kubernetes RBAC denies eviction in `tailscale`, `kube-system`,
`flux-system`, `longhorn-system`, `metallb-system`, `cert-manager`,
`cnpg-system`, and the other platform namespaces (`traefik-internal`,
`traefik-public`, `certificates`, `reflector`, `reloader`, `gpu-operator`,
`arc-systems`, `agent-sandbox-system`). CloudNativePG database pods still run
in app namespaces, so the bot can evict one there; it cannot evict the
operator. A new app namespace does not inherit eviction; add the Role and
RoleBinding with it.

It can list CloudNativePG clusters, backups, scheduled backups and poolers,
and it can proxy only `monitoring/kube-prometheus-stack-prometheus:9090`. It
cannot delete pods outright (that skips PDBs and could take down every
Longhorn instance manager at once), and cannot patch Deployments or Flux
objects: either would let it run arbitrary images or point Flux at other
manifests. Widen `tailnet-sre` only on purpose.

`cluster-admin` goes to the tailnet owner only, not `autogroup:admin`: a
cluster admin can read `flux-system/sops-age`, so making a friend a tailnet
Admin must not hand them the SOPS key.

## One-time tailnet setup

1. In the Tailscale admin console, enable **MagicDNS** and **HTTPS
   certificates** (DNS page). The API server proxy serves TLS with a tailnet
   certificate.
2. Paste the policy below into **Access controls** and fill in the groups.
   It replaces the default allow-all policy. The first grant keeps each
   person's own devices reachable from each other; anything else you relied on
   needs its own grant.
   Friend email addresses belong in the tailnet policy only, never in this
   repository: it is public.
3. Create an OAuth client (**Settings → OAuth clients**) with the
   **Devices Core** and **Auth Keys** write scopes, and tag `tag:k8s-operator`.
4. Encrypt its credentials into the repository and push:

    ```bash
    export SOPS_AGE_KEY_FILE=~/Projects/homelab/.agekey
    f=infrastructure/tailscale/tailscale-operator/app/operator-oauth.sops.yaml
    read -r "id?client_id: "; read -rs "secret?client_secret: "; echo
    kubectl create secret generic operator-oauth -n tailscale \
      --from-literal=client_id="$id" --from-literal=client_secret="$secret" \
      --dry-run=client -o yaml > "$f"
    sops --encrypt --in-place "$f"
    unset id secret
    ```

5. After Flux reconciles, the `autoApprovers` entry approves the subnet route
   on its own.

### Tailnet policy

```hujson
{
  "groups": {
    "group:k8s-viewers": ["friend@example.com"],
  },

  "tagOwners": {
    "tag:k8s-operator": ["autogroup:admin"],
    "tag:k8s":          ["tag:k8s-operator"],
    "tag:sre-bot":      ["autogroup:admin"],
  },

  "autoApprovers": {
    "routes": {"10.1.10.251/32": ["tag:k8s"]},
  },

  "grants": [
    {"src": ["autogroup:member"], "dst": ["autogroup:self"], "ip": ["*"]},

    // Reach the Kubernetes API proxy and the internal ingress.
    {
      "src": ["autogroup:owner", "group:k8s-viewers", "tag:sre-bot"],
      "dst": ["tag:k8s-operator"],
      "ip":  ["tcp:443"],
    },
    {
      "src": ["autogroup:owner", "group:k8s-viewers", "tag:sre-bot"],
      "dst": ["10.1.10.251/32"],
      "ip":  ["tcp:80", "tcp:443"],
    },

    // Which Kubernetes groups the API proxy impersonates.
    {
      "src": ["autogroup:owner"],
      "dst": ["tag:k8s-operator"],
      "app": {"tailscale.com/cap/kubernetes": [{"impersonate": {"groups": ["tailnet:admins"]}}]},
    },
    {
      "src": ["group:k8s-viewers"],
      "dst": ["tag:k8s-operator"],
      "app": {"tailscale.com/cap/kubernetes": [{"impersonate": {"groups": ["tailnet:viewers"]}}]},
    },
    {
      "src": ["tag:sre-bot"],
      "dst": ["tag:k8s-operator"],
      "app": {"tailscale.com/cap/kubernetes": [{"impersonate": {"groups": ["tailnet:sre"]}}]},
    },
  ],
}
```

## Adding a friend

1. Invite them to the tailnet (**Users → Invite**). The free Personal plan
   allows six users.
2. Add their login to `group:k8s-viewers` in the tailnet policy.
3. For web apps, add them to the right Authentik group.
4. They install Tailscale, sign in, and run the commands below. Linux clients
   need `--accept-routes` to use the ingress route; macOS, Windows and mobile
   accept routes by default.

    ```bash
    sudo tailscale set --accept-routes
    tailscale configure kubeconfig homelab-k8s
    kubectl get nodes
    ```

To remove someone, remove them from the tailnet. Their kubectl access and
their route to the ingress end at once.

## The SRE bot

Generate a reusable, pre-approved auth key tagged `tag:sre-bot`
(**Settings → Keys**), and give it to the bot's host. Run Tailscale there with
that key and `--accept-routes` (or as a `tailscale/tailscale` sidecar with
`TS_AUTHKEY` and `TS_EXTRA_ARGS=--accept-routes`), then
`tailscale configure kubeconfig homelab-k8s`. A tagged device does not expire
with a user's login. Rotate the key by revoking it in the admin console.

## Checks

```bash
kubectl -n tailscale get pods
kubectl get connector homelab-ingress
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # false
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "get", "resource": "secrets", "namespace": "flux-system"}}}
EOF
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # true
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "list", "group": "postgresql.cnpg.io", "resource": "clusters"}}}
EOF
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # true
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "get", "namespace": "monitoring", "resource": "services/proxy",
                                 "name": "kube-prometheus-stack-prometheus:9090"}}}
EOF
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # false
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "create", "namespace": "tailscale", "resource": "pods/eviction"}}}
EOF
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # false
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "create", "namespace": "kube-system", "resource": "pods/eviction"}}}
EOF
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<'EOF'   # true
{"apiVersion": "authorization.k8s.io/v1", "kind": "SubjectAccessReview",
 "spec": {"user": "x", "groups": ["tailnet:sre", "system:authenticated"],
          "resourceAttributes": {"verb": "create", "namespace": "homepage", "resource": "pods/eviction"}}}
EOF
```

Don't check these groups with `kubectl auth can-i --as`: the Omni kubeconfig's
proxy drops impersonation headers, so it answers for your own admin identity.

From a tailnet device off the LAN, `kubectl get nodes` works through the
`homelab-k8s` context, and `curl -I https://longhorn.int.harville.dev` returns a
redirect to Authentik.
