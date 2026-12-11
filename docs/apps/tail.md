# Tail

[Tail](https://github.com/Harville-Labs/Tail) is Harville Labs' open-source
issue tracker with two-way GitHub and GitLab sync. It runs at
`https://tail.verusdatum.dev` from its published Helm chart
(`oci://ghcr.io/harville-labs/charts/tail`, `OCIRepository` `tail`, held to
`0.1.x`).

## Shape

- Two web and two worker replicas. Web pods are stateless; workers share
  Tail's job queue in Postgres.
- PostgreSQL from CloudNativePG (`tail-postgres`, three instances, synchronous
  standby), archived to SeaweedFS through `config-backup-s3` with a nightly
  backup at 02:45. The chart reads the `uri` key of `tail-postgres-app`.
- Attachments in the SeaweedFS bucket `tail`, with an identity that can only
  touch that bucket (`tail-s3`).
- Public route on `traefik-public`. There's no ForwardAuth: webhooks from
  GitHub, GitLab, Slack, and Discord, the feedback-form intake endpoint, and
  API and MCP clients all reach Tail without a browser session, and Tail checks
  each of them itself.
- Sign-in is Authentik only (`AUTH_PASSWORD_ENABLED=false`, confidential OIDC
  client `tail`, secret `tail-oidc` shared with the blueprint). Members of
  **Tail Users**, **Tail Admins**, **Verus Datum**, or **authentik Admins** may
  sign in.
  **Tail Admins** and **authentik Admins** become Tail instance admins at every
  sign-in; removing someone from those groups demotes them at their next one.
- Tail's provider uses the generic `stealth-authentication` flow: a black
  background, no welcome text, and the GitHub and Google buttons.
  The logo, favicon and tab title still come from the `auth.harville.dev` brand.
- Rate limits key on `CF-Connecting-IP`, since every request arrives from a
  Cloudflare edge.

## DNS

`tail.verusdatum.dev` and `project.verusdatum.dev` are proxied `CNAME`s to
`home.harville.dev` in the `verusdatum.dev` Cloudflare zone, created by hand like
the other public names. `project.verusdatum.dev` redirects permanently to
`tail.verusdatum.dev` (`project-redirect.yaml`): Tail's sign-in cookies, the
Authentik callback, and GitHub App webhooks all use the one origin.
The wildcard certificate covers `verusdatum.dev` and `*.verusdatum.dev`.

## Secrets

- `tail-secret-key` holds `TAIL_SECRET_KEY`. It encrypts the GitHub and GitLab
  tokens saved in Tail and signs sessions. Changing it signs everyone out and
  makes every saved integration token unreadable, so rotate it only with a plan
  to re-enter them.
- Email is on: alerts, daily digests, and invites go out through Cloudflare's
  SMTP (`smtp.mx.cloudflare.net`, the shared `cloudflare-smtp` token) from
  `tail@harville.dev`. Sign-in is Authentik only, so Tail sends no password
  resets; Authentik does.

## Checks

```bash
kubectl -n tail get pods
kubectl -n tail get cluster.postgresql.cnpg.io tail-postgres
curl -fsS -o /dev/null -w '%{http_code}\n' https://tail.verusdatum.dev/sign-in
```
