# Excalidraw

[ExcaliDash](https://github.com/ZimengXiong/ExcaliDash) serves Excalidraw with
server-side storage, collections and live collaboration. It is public at
`https://excalidraw.harville.dev`, behind Authentik. There is no internal route.

## Layout

One pod holds the ExcaliDash backend and frontend. The frontend proxies `/api`
to the backend over the pod's loopback address. Drawings live in SQLite on the
`excalidraw-data` PVC.

## Data and replication

The PVC uses `longhorn-retain` with the default three replicas, so one replica
sits on each of three nodes and any single node can fail without data loss. SQLite
allows only one writer, so the Deployment runs one pod with a `Recreate`
strategy. A node failure means a short outage while the pod reschedules, not data
loss.

The backend writes a SQLite backup daily at 04:00 UTC and keeps 14. They sit on
the same volume, so they protect against a bad edit or deletion, not against
losing the volume. The volume also keeps three daily Longhorn snapshots and is
in the `offsite` group, so a weekly backup goes to Cloudflare R2. See
[Backup and recovery](../operations/backups.md).

## Access

Authentik guards the site twice:

1. The Ingress uses the `authentik-forwardauth` middleware, so a visitor without
   an Authentik session never reaches ExcaliDash. The `Excalidraw Gate`
   application holds that proxy provider and is hidden from the Authentik
   library.
2. ExcaliDash runs with `AUTH_MODE=oidc_enforced` and signs users in through the
   `Excalidraw` OAuth2 application. There are no local passwords, and drawings
   belong to the Authentik account.

Both applications admit the `Excalidraw Users` group and `authentik Admins`. To
give someone access, add them to `Excalidraw Users` in Authentik.

### Public share links

A drawing with a link share is viewable, and editable if the link allows it,
without an Authentik login. `ingress-public.yaml` is a second Ingress with no
middleware for the paths a share page needs: `/shared`, the frontend's static
files, `/socket.io`, `/api/auth/status`, `/api/csrf-token`, `/api/drawings` and
`/api/files`. Traefik prefers these longer paths over the gated `/`.

Past that point ExcaliDash's backend decides. It returns 401 for any drawing
that has no active link share, so private drawings stay private. The dashboard,
the editor at `/editor`, sign-in and the admin pages stay behind Authentik.
Create a link from a drawing's share dialog in ExcaliDash. A new link replaces
the previous one for that drawing.

The OAuth2 client secret lives in `excalidraw-oidc` in
`clusters/homelab/apps/secrets/`. Reflector copies it to `authentik`, where the
blueprint reads it, and to `excalidraw`, where the backend reads it.

## First use

Open the site and sign in with Authentik. ExcaliDash creates the account on
first sign-in, and the first account becomes the admin. The backend generates
and keeps its JWT and CSRF secrets on the volume.
