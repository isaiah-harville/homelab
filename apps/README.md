# Apps Layout

One folder per namespace, one folder per app inside it:

```
apps/<namespace>/
  kustomization.yaml   # namespace.yaml + each <app>/ks.yaml
  namespace.yaml
  <app>/
    ks.yaml            # the app's own Flux Kustomization
    app/               # manifests, kustomization.yaml, *.sops.yaml
```

Each `ks.yaml` is a Flux `Kustomization` in `flux-system` that applies `app/`
into its `targetNamespace` and reports its own health. A namespace folder is
deployed once it is listed in `clusters/homelab/apps/kustomization.yaml`.

Some apps keep their manifests in their own repository. Each of those has a
`GitRepository` and an `<app>-upstream` Flux `Kustomization` that applies the
repository's deploy path: `swing-thoughts`, `innerswings-api`,
`harville-labs/website`, `switchback-site`, and `opendiagnostics`. `openvitae`
installs a Helm chart from its Git repository. `hatch`, `tail`, and
`inquizitive` install published charts from an OCI or Helm repository.
