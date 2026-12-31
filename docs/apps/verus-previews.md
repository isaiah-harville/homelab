# Verus Datum previews

Pull requests in `Verus-Datum/site` can be deployed as previews at
`https://vd-pr-<n>.verusdatum.dev`. The previews run on AWS, beside Verus
Datum's staging environment, and the site repository owns all of it: the
workflow, the Terraform and the docs. Nothing about them runs on this cluster.

Staging itself, `https://verusdatum.dev`, sits behind the same sign-in. It
does not replace Verus Datum's own accounts: a visitor signs in to Authentik
first, then to the site as usual.

This repository only signs people in. The staging load balancer's
`authenticate-oidc` action sends each visitor to Authentik at
`auth.harville.dev`, and Authentik decides who gets in.

## Access

Authentik's `Verus Previews` application has an OAuth2 provider with:

| Setting | Value |
|---|---|
| Client ID | `verus-previews`, confidential |
| Issuer | `https://auth.harville.dev/application/o/verus-previews/` |
| Redirect URIs | regex `https://vd-pr-[0-9]+\.verusdatum\.dev/oauth2/idpresponse`; strict `https://verusdatum.dev/oauth2/idpresponse` and `https://www.verusdatum.dev/oauth2/idpresponse` |
| Scopes | `openid email profile` |

The regex lets every preview host use one client, and the two strict entries
add staging. Authentik matches each against the whole redirect URI, so no other
host or path is accepted. Claims are left
out of the ID token because the load balancer reads them from the userinfo
endpoint and refuses claims over 11 KB.

Members of **Verus Datum** and **authentik Admins** get in. The **Verus Datum**
group was created in the Authentik UI, and its members are added there by
hand, so no names or addresses are in this public repository. The blueprint
declares the group by name only, which adopts the existing one instead of
creating a duplicate, and binds it to this application and to Tail.

The load balancer keeps its own session. Removing someone from the group stops
new sign-ins, but an open session lasts until the listener rule's session
timeout.

## Rotating the client secret

The client secret is one random value stored in two places: the SOPS Secret
`verus-previews-oidc` here, which Authentik reads as
`VERUS_PREVIEWS_OIDC_CLIENT_SECRET`, and the GitHub secret
`AUTHENTIK_PREVIEW_CLIENT_SECRET` in both the `preview` and `staging`
environments of `Verus-Datum/site`. Authentik reads the variable only when it
imports the blueprint.

1. From the repository root, run this. It generates a new value and writes the
   encrypted Secret without writing the value in plain text or printing it:

   ```bash
   export SOPS_AGE_KEY_FILE=$PWD/.agekey
   f=apps/authentik/authentik/app/verus-previews-oidc.sops.yaml; s=$(openssl rand -hex 32) && printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: verus-previews-oidc\ntype: Opaque\nstringData:\n  client-secret: "%s"\n' "$s" | sops --encrypt --input-type yaml --output-type yaml --filename-override "$f" /dev/stdin > "$f"; unset s
   ```

2. Copy the value to both GitHub environments without printing it. `gh` must be
   signed in as an admin of `Verus-Datum/site`:

   ```bash
   for e in preview staging; do
   	sops --decrypt --extract '["stringData"]["client-secret"]' "$f" \
   		| gh secret set AUTHENTIK_PREVIEW_CLIENT_SECRET --env "$e" --repo Verus-Datum/site
   done
   ```

3. Set the `homelab.harville.dev/secrets-imported` label at the top of
   `blueprint.yaml` to today's date. Reloader restarts Authentik when that ConfigMap changes,
   so Authentik starts with the new variable and imports the blueprint again.
   Changing the Secret alone restarts nothing. Commit both files and open a PR.

## Checks

```bash
# The provider answers for the previews' issuer
curl -s https://auth.harville.dev/application/o/verus-previews/.well-known/openid-configuration | jq .issuer

# The Secret Authentik reads
kubectl -n authentik get secret verus-previews-oidc
```
