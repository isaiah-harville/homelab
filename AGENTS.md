# AGENTS.md

GitOps repo for the homelab Talos cluster. Flux applies `clusters/homelab/`.

Check: `xfmt .` formats, lints, builds every kustomization and checks the policy.
`xfmt.toml` lists the checks. Install: `cargo install xfmt --locked`

Secrets: `*.sops.yaml` and files under any `secrets/` folder are SOPS with age.
The key is `.agekey` at the repo root, gitignored and never committed:
`export SOPS_AGE_KEY_FILE=$PWD/.agekey`. The SOPS MAC covers unencrypted
fields too, so change any field, annotations included, with `sops set` or
`sops edit`, never by hand.

## Layout

- `apps/<namespace>/<app>/`: `ks.yaml` (Flux Kustomization) and `app/`
- `infrastructure/<namespace>/<component>/`: cluster plumbing, same shape
- `infrastructure/sources/`: Helm and OCI repositories
- `clusters/homelab/`: Flux composition and shared secrets
- `talos/`, `terraform/omni/`: Talos machines and the Omni cluster
- `omni-server/`: the Omni host
