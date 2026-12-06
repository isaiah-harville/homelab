# Verus Datum previews

Pull requests in `Verus-Datum/site` can be deployed as previews at
`https://vd-pr-<n>.verusdatum.dev`. The site repository owns the workflow, the
manifests and the scripts (`.github/workflows/preview.yml`, `deploy/preview/`).
This repository owns where they run. Why a CI job applies them instead of Flux
is in [the decision record](../decisions/verus-previews-imperative-deploys.md).

## Shape

- Namespace `verus-previews` (`apps/verus-previews/`), Pod Security
  `baseline`. Every preview shares it.
- Per PR: the GUI and API Deployments and Services, an app Secret, and one
  Ingress on `traefik-public` that sends `/` to the GUI behind the Authentik
  ForwardAuth middleware. The API is ClusterIP only. Every object carries
  `app.kubernetes.io/part-of: verus-preview` and `verus-datum.dev/pr: "<n>"`.
- The database is a Supabase branch (`pr-<n>`) of the hosted staging project.
  Browsers and the servers call it directly; nothing about Supabase runs here.
- TLS comes from the `default` TLSStore, like every other Ingress; the
  wildcard certificate covers `*.verusdatum.dev`. Cloudflare DNS has a
  wildcard `*.verusdatum.dev` record, so a new preview host needs no DNS change.
- Previews run unreviewed pull request code, so they live on `verusdatum.dev`,
  not `harville.dev`. On `harville.dev` they would be same-site with the
  homelab's own apps and could set cookies for all of them.
- The workflow runs on the `verus-previews` ARC runner scale set
  (`infrastructure/arc-systems/actions-runner-controller/app/`), at most one
  runner, as ServiceAccount `arc-runners/verus-previews-deployer`. That account
  is bound to the `preview-deployer` Role in `verus-previews` and nothing else.

## Access

Authentik's `Verus Previews` application uses a domain-level (`forward_domain`)
proxy provider with cookie domain `verusdatum.dev`, so one provider covers every
`vd-pr-<n>` host. Members of **Verus Datum** and **authentik Admins** get in.

The **Verus Datum** group was created in the Authentik UI, and its members are
added there by hand, so no names or addresses are in this public repository.
The blueprint declares the group by name only, which adopts the existing one
instead of creating a duplicate, and binds it to this application and to Tail.

Sign-in runs on `auth.verusdatum.dev`, a second host for authentik-server
(`apps/authentik/authentik/app/ingress.yaml`). After it, the session cookie is
set for `.verusdatum.dev`, so the browser also sends it to Tail and every other
`*.verusdatum.dev` host. It only opens the previews.

## Turning the runner on

The scale set's HelmRelease is committed but not listed in
`infrastructure/arc-systems/actions-runner-controller/app/kustomization.yaml`,
because the listener can't start without its registration secret. To turn it
on:

1. Create the credential. Prefer a GitHub App owned by the `Verus-Datum`
   organization, installed on `site` only, with repository permissions
   **Administration: read and write** and **Metadata: read**. Note its app id
   and installation id and download a private key. A fine-grained personal
   access token for `Verus-Datum/site` with **Administration: read and write**
   also works.
2. From the repository root, write
   `infrastructure/arc-systems/actions-runner-controller/app/verus-previews-github-config.sops.yaml`:

   ```yaml
   apiVersion: v1
   kind: Secret
   metadata:
     name: verus-previews-github-config
     namespace: arc-runners
   type: Opaque
   stringData:
     github_app_id: "<app id>"
     github_app_installation_id: "<installation id>"
     github_app_private_key: |
       -----BEGIN RSA PRIVATE KEY-----
       ...
       -----END RSA PRIVATE KEY-----
   ```

   For a token, use a single `github_token: <token>` key instead.
3. Encrypt it in place and check that every `stringData` value is
   `ENC[...]`:

   ```bash
   sops --encrypt --in-place infrastructure/arc-systems/actions-runner-controller/app/verus-previews-github-config.sops.yaml
   ```

4. In that directory's `kustomization.yaml`, replace the comment about the
   scale set with these two entries, then commit and open a PR:

   ```yaml
     - verus-previews-github-config.sops.yaml
     - verus-previews-runner-scale-set.helmrelease.yaml
   ```

5. After Flux applies it, the listener pod appears in `arc-systems` and the
   runner shows as online under the site repository's Actions runners:

   ```bash
   kubectl -n arc-runners get autoscalingrunnerset verus-previews
   kubectl -n arc-systems get pods
   ```

## Operations

```bash
# What is deployed
kubectl -n verus-previews get deploy,svc,ingress,secret -l app.kubernetes.io/part-of=verus-preview

# Remove one preview by hand (the workflow's destroy does this, and deletes the branch)
kubectl -n verus-previews delete deploy,svc,ingress,secret,configmap -l verus-datum.dev/pr=<n>
```

Deleting objects by hand leaves the Supabase branch behind. Run the workflow's
`destroy` instead when you can.
