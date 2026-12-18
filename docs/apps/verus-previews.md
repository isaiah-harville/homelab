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

## Setting the client secret

The client secret is one random value stored in two places: the SOPS Secret
`verus-previews-oidc` here, which Authentik reads as
`VERUS_PREVIEWS_OIDC_CLIENT_SECRET`, and the GitHub secret
`AUTHENTIK_PREVIEW_CLIENT_SECRET` in both the `preview` and `staging`
environments of `Verus-Datum/site`. The HelmRelease marks the variable optional, so Authentik
runs without it; until it is set, the provider's secret is empty and sign-in
from a preview or staging fails.

1. From the repository root, run this. It generates the value, writes the
   encrypted Secret without ever writing it in plain text, and prints the next
   command. It never prints the value.

   ```bash
   f=apps/authentik/authentik/app/verus-previews-oidc.sops.yaml; s=$(openssl rand -hex 32) && printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: verus-previews-oidc\ntype: Opaque\nstringData:\n  client-secret: "%s"\n' "$s" | sops --encrypt --input-type yaml --output-type yaml --filename-override "$f" /dev/stdin > "$f"; unset s; grep -q 'client-secret: ENC\[' "$f" && echo "Encrypted $f. Add it to the kustomization, then copy the value to GitHub without printing it:" && for e in preview staging; do echo "  sops --decrypt --extract '[\"stringData\"][\"client-secret\"]' $f | gh secret set AUTHENTIK_PREVIEW_CLIENT_SECRET --env $e --repo Verus-Datum/site"; done
   ```

2. In `apps/authentik/authentik/app/kustomization.yaml`, replace the comment
   about `verus-previews-oidc.sops.yaml` with this entry:

   ```yaml
     - verus-previews-oidc.sops.yaml
   ```

3. Run the two `sops --decrypt ... | gh secret set ...` commands it printed,
   one for `preview` and one for `staging`. The
   decrypt needs the age key
   (`export SOPS_AGE_KEY_FILE=~/Projects/homelab/.agekey`), and `gh` must be
   signed in as an admin of `Verus-Datum/site`.
4. Change the `Last:` date in the comment above `verus-previews-provider` in
   `blueprint.yaml`. Reloader restarts Authentik when that ConfigMap changes,
   so it starts with the new variable and imports the blueprint again.
   Creating the Secret alone restarts nothing. Commit the three files and open
   a PR.

To rotate the secret, run the same steps again.

## Checks

```bash
# The provider answers for the previews' issuer
curl -s https://auth.harville.dev/application/o/verus-previews/.well-known/openid-configuration | jq .issuer

# Authentik's server has the variable once the Secret exists
kubectl -n authentik get secret verus-previews-oidc
```
