# Authentication operations

## Headlamp access

Headlamp is exposed only by the internal Traefik instance. It has no
ForwardAuth middleware, so its login page still loads when Authentik is down.

Headlamp signs people in with Authentik through the Authorization Code flow
with PKCE. Both Headlamp and Kubernetes use issuer
`https://auth.harville.dev/application/o/headlamp/` and audience `headlamp`.
Kubernetes maps the `groups` claim with an `oidc:` prefix; only
`oidc:authentik Admins` is bound to `cluster-admin`.

If Authentik is unavailable, mint a short-lived break-glass token from an
existing administrative kubeconfig and paste it into Headlamp:

```bash
kubectl create token headlamp-break-glass -n headlamp --duration=15m
```

The break-glass ServiceAccount does not automount its token and no long-lived
token Secret is stored. Do not enable Headlamp's
`unsafeUseServiceAccountToken`. It gives every client that reaches the internal
URL cluster-admin access.

## Authentik availability

Two stateless Authentik server replicas handle the UI, API, OIDC, and the
embedded proxy outpost. Two stateless worker replicas apply blueprints and run
background tasks. Sessions, cache, configuration, and task coordination live in
PostgreSQL. Authentik doesn't use Redis. Both deployments use required hostname
anti-affinity, topology spreading, and a disruption budget that keeps one
replica up.

The `authentik-postgres` CloudNativePG cluster has three instances on separate
nodes. It uses quorum synchronous replication (`ANY 1`) with
`dataDurability: preferred`: a commit waits for one standby while a standby is
up, and the primary keeps accepting writes when none is.

Each instance has a retained 10 GiB volume on the `longhorn-database`
StorageClass, which keeps one Longhorn replica. PostgreSQL already keeps three
copies, so Longhorn replicas would turn them into nine. The volumes are in the
Longhorn `rolling` group, so they keep no snapshots. Barman backs the database
up instead (see [Backup and recovery](backups.md)).

## Bootstrap and configuration ownership

The `authentik-core` SOPS Secret bootstraps the built-in `akadmin` account with a
Django password hash, an API token, and an email address. Authentik reads these
values only when it first initializes the database. The mounted `Homelab`
blueprint owns the groups, the proxy applications and providers, the OIDC
providers, the groups claim, and the embedded-outpost assignments. Users and
MFA factors are enrolled through the UI.

## Editing the blueprints

- **Client secrets are read only on import.** Authentik reads a `client_secret`
  from the environment when it imports a blueprint, and it imports one only when
  the file changes. After you rotate `tail-oidc` or `verus-previews-oidc`, or if
  a worker imported the file without the variable, set the
  `homelab.harville.dev/secrets-imported` label at the top of `blueprint.yaml` to
  today's date. For `hatch-oidc`, do the same in `hatch-blueprint.yaml`.
- **Order matters.** `!KeyOf` finds only entries above it in the file, so define
  an entry before its first use. `groups-scope` comes early because
  `tail-provider` needs it.
- **To retire an app, set its entries to `state: absent`.** Authentik then deletes
  the application, provider and groups, and the policy bindings go with the
  application. If you only remove the entries, the objects stay. The entries for
  Harbor, Primer and Open WebUI do this.
- **Discovery runs every two minutes.** During a rollout, old and new workers can
  mount different versions of the file. The schedule makes sure that the newest
  one is imported once the old workers have exited.

## How apps without ForwardAuth sign in

| App | Sign-in | Why |
| --- | --- | --- |
| MLflow | Its own OIDC (`mlflow-oidc-auth`) | The Python client can hold a personal access token instead of a browser session. The plugin builds its callback path from the forwarded headers, so the redirect rule fixes the host and not the path. |
| Seerr | Its own OIDC preview | Authentik keeps control of sessions, new users and access. |
| Jellyfin, web | OIDC | |
| Jellyfin, TV and native apps | Authentik's LDAP outpost | They need a username and password. Jellyfin creates its local user at the first sign-in through the LDAP plugin. |

LDAP clients can't go through the browser and MFA steps, so the outpost uses its
own flow, `jellyfin-ldap-authentication`, which only checks the password and
starts a session. The outpost runs the provider's `authorization_flow` as its
bind flow.

## Recovery checks

```bash
kubectl -n authentik get pods -l app.kubernetes.io/instance=authentik -o wide
kubectl -n authentik get cluster.postgresql.cnpg.io authentik-postgres
curl -fsS -o /dev/null -w '%{http_code}\n' \
  https://grafana.harville.dev/outpost.goauthentik.io/ping
curl -fsS https://auth.harville.dev/application/o/headlamp/.well-known/openid-configuration \
  | jq -e '.issuer == "https://auth.harville.dev/application/o/headlamp/"'
```

Expect two Ready server pods, two Ready worker pods, three healthy PostgreSQL
instances, HTTP 204 from the outpost ping, and the exact Headlamp issuer. Check
the Authentik Admin UI under **Customization → Blueprints** for a successful
`Homelab` application. If OIDC is down, use the 15-minute Headlamp break-glass
token above.

## Stealth sign-in flow

`stealth-authentication` is a sign-in flow with no homelab wording: a black
background, the title "Sign in", and the GitHub and Google sign-in
buttons. It reuses the default flow's password, MFA and login stages, so
it signs people in the same way. To give an OIDC or proxy provider this screen,
set its `authentication_flow` to
`!Find [authentik_flows.flow, [slug, stealth-authentication]]` in the
blueprint. The logo, favicon and tab title still come from the
`auth.harville.dev` brand. Tail uses it.

## Password reset

People who sign in with a password can reset it themselves: "Forgot password?"
under the sign-in form (the normal and stealth screens) asks for their email or
username and emails a link that works for 30 minutes. The link opens "Reset your
password", sets the new password, and signs them in. Five requests per five
minutes are allowed per account.

Mail goes out through Cloudflare's SMTP (`smtp.mx.cloudflare.net`, the shared
`cloudflare-smtp` token), like Books and Alertmanager. The flow is `default-recovery-flow` in
`customization-blueprint.yaml.tpl`, built like authentik's
`flows-recovery-email-verification` example.

An admin can still send someone a link directly: Directory → Users → the user →
Create recovery link. People who sign in with GitHub or Google have no password
here and recover through that provider.

## Who can get an account

Only admins create accounts (Directory → Users). GitHub and Google are
sign-in methods, not sign-up: their sources have no enrollment flow. A person
signs in with either one when the provider's email matches the email on their
authentik account; the first such sign-in links the two. Anyone else is refused
at the sign-in screen. Create the account with the email the person uses for
GitHub or Google.
