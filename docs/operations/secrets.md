# Secrets

Kubernetes Secret manifests are encrypted with SOPS and age. Git stores only
ciphertext and SOPS metadata.

## Create or edit a secret

Run SOPS from the repository root so it finds `.sops.yaml`. The age key is
`.agekey` at the root, which is gitignored:

```bash
export SOPS_AGE_KEY_FILE=$PWD/.agekey
sops apps/<namespace>/<app>/app/example.sops.yaml
```

The SOPS MAC covers unencrypted fields too. Change any field, annotations
included, with `sops edit` or `sops set`, never by hand.

For a new manifest, write the Kubernetes Secret as `<name>.sops.yaml` in the
app's `app/` directory (or, if apps in several namespaces need it, in
`clusters/homelab/apps/secrets/` with reflector annotations) and encrypt it
before staging:

```bash
sops --encrypt --in-place apps/<namespace>/<app>/app/example.sops.yaml
```

Confirm that values under `data` or `stringData` are encrypted before
committing.

## Cluster decryption

Flux reads the age identity from the `sops-age` Secret in `flux-system`.
Kustomizations containing encrypted resources declare the SOPS decryption
provider and Secret reference.

## Rotation

1. Update the encrypted manifest with SOPS.
2. Reconcile the owning Flux Kustomization.
3. Restart workloads that read the Secret only at process startup.
4. Revoke the old credential at its issuing system.

Reloader restarts the workloads it watches when their Secrets change. Other
workloads copy the SOPS MAC into a pod annotation, so a change to the encrypted
content rolls them out. Use that pattern only for workloads that don't reload Secret data
themselves.

## Recovery

Keep an encrypted copy of `.agekey` outside the cluster and outside this
repository. During cluster recovery, restore it before reconciling
encrypted infrastructure or applications.
