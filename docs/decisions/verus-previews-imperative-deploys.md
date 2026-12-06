# Verus Datum previews are deployed by CI, not Flux

Status: accepted

## Context

Verus Datum (`Verus-Datum/site`, a private repository) wants a preview of a
pull request on demand. Someone runs a workflow with the PR number, the PR is
served at `vd-pr-<n>.verusdatum.dev`, and closing the PR removes it. Each
preview is a GUI Deployment, an API Deployment, their Services, one Secret
with the app's settings, and one Ingress. Its database is a hosted Supabase
branch of the staging project, created and deleted by the same workflow, so
nothing about Supabase runs in this cluster.

Everything else in the cluster is declared in this repository and reconciled
by Flux. Previews could follow that model in two ways:

- The site workflow commits manifests for each preview to this repository and
  Flux applies them. This puts a write credential for a public infrastructure
  repository in another organization's CI, adds a commit to `main` for every
  deploy and teardown, and makes a preview wait for a Flux interval.
- A Flux `GitRepository` and `Kustomization` per preview, pointed at the PR's
  branch in the site repository. Flux would need read access to a private
  repository in another organization, and a per-PR Flux object still has to
  be created and deleted by something outside Flux.

## Decision

A GitHub Actions job applies previews with `kubectl`, from an in-cluster runner
confined to one namespace.

- The `verus-previews` ARC runner scale set registers only with
  `Verus-Datum/site` and runs as `arc-runners/verus-previews-deployer`.
- That account's only rights are the `preview-deployer` Role in
  `verus-previews`: create and delete Deployments, Services, Secrets,
  ConfigMaps and Ingresses, and read pods, logs, events and ReplicaSets. It has
  no cluster-scoped rights and nothing in any other namespace.
- Flux owns the boundary, not the contents: the namespace, its Pod Security
  labels, the Role and RoleBinding, the runner scale set and the Authentik
  provider that gates the hosts. Flux never prunes preview objects, because
  they are not in its inventory.

## Consequences

- A preview is up as soon as its job finishes, and no PR adds commits here.
- The contents of `verus-previews` are not in Git. To see what is running,
  list it: `kubectl -n verus-previews get all,ingress,secret -l
  app.kubernetes.io/part-of=verus-preview`.
- A preview is cheap to lose. Rebuilding the cluster drops every preview, and
  rerunning the workflow restores one.
- Any workflow in `Verus-Datum/site` that targets `runs-on: verus-previews`
  acts as the deployer and can read every preview's Secret. Keeping the site
  repository private, with fork pull request workflows off, keeps that set of
  people to its collaborators.
- If a stale preview is left behind (the teardown job failed), delete its
  objects by the `verus-datum.dev/pr` label, or delete and let Flux recreate
  the whole namespace.
