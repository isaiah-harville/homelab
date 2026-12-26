# Backup and recovery

Omni's state, the Postgres databases, Longhorn volumes, Terraform state, and
the SOPS key each have their own backup and restore path.

## Omni state

Omni stores its embedded databases under the `data/` directory on its host.
`omni-backup.timer` on the
[CoreOS host](../omni-server/coreos/README.md#backups-and-restore) stops Omni and Dex
every Sunday at 02:45 and before any Omni upgrade. It archives `data/`, the GPG
key, TLS and `.env`, and encrypts the archive to the repo's age recipient. The
host keeps two weeks of archives in `/var/lib/omni/backups/`, so copy one off
the host before risky changes. The
[CoreOS host runbook](../omni-server/coreos/README.md#backups-and-restore) has the restore
steps.

Omni also takes etcd snapshots of the cluster every 24 hours and writes them to
the `backups` bucket in SeaweedFS. The Omni Terraform provider has no field for
the cluster's backup configuration, so the S3 settings are applied with
`omnictl` (see the [Omni runbook](../omni-server/README.md)).

## Postgres databases

Every CloudNativePG cluster (Authentik, Inquizitive, innerswings, MLflow,
switchback-site, and Tail) backs up through the Barman Cloud plugin to the
`backups` bucket in SeaweedFS, under `config/<cluster>`. Each one archives WAL
continuously and takes a base backup on Sundays between 01:30 and 03:00, which
together allow point-in-time recovery. Retention is `retentionPolicy: 14d` on
each cluster's barman `ObjectStore`, and the plugin prunes its own backups.

Authentik's database matters most: users, groups, OIDC providers and flows
exist only there. Its backups have alerts in
`apps/authentik/authentik/app/postgres-alerts.yaml`: `CNPGBackupFailing`,
`CNPGNoRecentBackup` and `CNPGWALArchiveFailing`. Watch the WAL alert most
closely. WAL archiving can break while weekly base backups keep succeeding,
which leaves no point-in-time recovery between them.

`seaweedfs-backup-prune` never deletes anything under `config/`. Deleting a WAL
segment or base backup by age breaks the recovery chain that later backups
depend on.

## Longhorn volumes

Volumes get a daily Longhorn snapshot unless their PVC is in the `rolling`
group. CloudNativePG volumes, the book library, and Loki are in `rolling`, and
`longhorn-single` volumes such as Prometheus and Alertmanager join it through
their StorageClass. Barman already backs up the databases, and the rest can be
fetched again or rebuilt. Volumes that can't be fetched again also get a weekly
Longhorn backup to the NAS. Media files, model caches, Prometheus
history and Orion's frames have no copy outside the cluster. [Storage](storage.md)
describes the recurring-job groups.

## Copies on the NAS

SeaweedFS stores its data on Longhorn volumes on the same nodes. It covers
application-level loss but not the loss of the cluster or its disks. Two weekly
jobs copy state over NFS to the `homelab_backups` share on the UNAS Pro
(10.1.10.143), and both keep two weeks:

| What | How | When (UTC) |
| --- | --- | --- |
| Postgres base backups and WAL, Omni snapshots | `nas-backup-sync` CronJob (rclone) mirrors the whole `backups` bucket to `seaweedfs/` | Sundays, 05:00 |
| Volumes whose PVC has `recurring-job-group.longhorn.io/weekly-backup: enabled` | Longhorn `weekly-backup` recurring job, to `longhorn/`, keeping two | Sundays, 03:00 |

Nothing is copied off-site. Losing the cluster and the NAS together loses
the backups.

`sync` mirrors deletions too. Files it deletes or overwrites move to
`seaweedfs-deleted/` and are kept until they are 14 days old, so objects
SeaweedFS loses without an error can still be recovered from the NAS.

A volume opts in through its PVC labels in Git. Longhorn keeps group membership
on the Volume and never copies it from the PVC, so the hourly `volume-groups`
job copies the PVC's groups onto its volume. Look for a volume that is labelled
in Git but missing from the group when a backup is missing.

To restore, create a volume from the Longhorn backup on the backup target. To
restore a Postgres cluster, use `bootstrap.recovery` as described in
[Flux layout and moves](flux-layout.md).

## Pruning the backups bucket

Omni doesn't prune its S3 snapshots. The `seaweedfs-backup-prune` CronJob runs
daily at 07:00 and deletes objects older than 76 hours everywhere in the
`backups` bucket except `config/`.

Omni's backup interval counts from the previous backup, not from a clock time.
The prune schedule doesn't run right after a backup, so keep the age well above
the 24-hour interval.

To change retention:

1. Change `--min-age` in
   `apps/seaweedfs/seaweedfs/app/backup-prune-cronjob.yaml`.
2. Leave enough overlap to keep several usable snapshots.
3. Run the job by hand and confirm the recent snapshots remain.

## Home automation

The home-automation stack has five `longhorn-retain` PVCs:

- `otbr-data`: active Thread operational dataset and OTBR state.
- `matter-server-data`: Matter fabric, credentials, and commissioned nodes.
- `zigbee2mqtt-data`: Zigbee network key, device database, names, and backups.
- `mosquitto-data`: broker database and retained MQTT messages.
- `home-assistant-config`: Home Assistant database, `.storage`, dashboards,
  integrations, automations, scripts, scenes, and HomeKit pairing state.

Restore them in that order: OTBR, Matter Server, Zigbee2MQTT, Mosquitto, then
Home Assistant. Restore the Thread and Matter volumes from matching recovery
points. Restoring only one can invalidate device commissioning state.

All five keep three daily Longhorn snapshots and are in the `weekly-backup` group, so
a weekly copy lives on the NAS. Snapshots are the fast local recovery points. The NAS is
what survives losing the cluster. Export the Thread dataset before an OTBR
upgrade, and don't create a replacement Thread network during recovery.

## Terraform state

Terraform state uses the Kubernetes backend. If the state Secret is lost, Omni
remains authoritative and the resources can be imported again. See the
[Terraform runbook](../terraform/omni/README.md#if-state-is-lost).

## SOPS identity

The age private key is not in Git. The working copy is `.agekey` at the repo
root, which is gitignored. Keep an encrypted copy outside the cluster, and
restore the `flux-system/sops-age` Secret before encrypted Flux Kustomizations
reconcile.

## Recovery order

1. Restore or start Omni: install the
   [CoreOS host](../omni-server/coreos/README.md) and `omni-restore` a host
   backup into it.
2. Recreate the Talos cluster and get a kubeconfig.
3. Restore the SOPS age identity.
4. Bootstrap or reconcile Flux.
5. Restore application data that reconciliation can't rebuild.
6. Import the Terraform resources again if their Kubernetes state was lost.
