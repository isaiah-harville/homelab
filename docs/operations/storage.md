# Storage

Longhorn provides the default Kubernetes StorageClass. Talos machine patches
prepare the storage disks and make their mount points visible to Longhorn.

## Node preparation

A storage node needs the matching machine configuration:

- `longhorn-disk.yaml` defines and mounts a dedicated storage volume.
- `longhorn-root-disk.yaml` exposes storage on a chosen single-disk node
  without claiming a second disk.
- `longhorn-storage-node.yaml` labels the node for disk creation.
- The Talos image includes the system extensions Longhorn needs.

Apply storage patches only when the disk layout is right for that machine.
Installation selectors and storage selectors are machine-specific.

Longhorn stores data under `/var/mnt/longhorn` and reserves 20% of each disk it
creates for the node.

## StorageClasses

| Class | Replicas | Reclaim | Use for |
| --- | --- | --- | --- |
| `longhorn` (default) | 3 | `Delete` | General data |
| `longhorn-retain` | 3 | `Retain` | Data whose volume must survive an accidental PVC deletion |
| `longhorn-media` | 2 | `Delete` | The shared `media-pool` |
| `longhorn-database` | 1 | `Retain` | CloudNativePG instances, which replicate themselves |
| `longhorn-single` | 1 | `Delete` | Data that is fine to lose with a node. No snapshots. |

Replicas are spread across nodes with strict anti-affinity. Every class except
`longhorn` uses best-effort data locality, so Longhorn prefers a replica on the
workload's node without making attachment depend on it. A PVC can't change
StorageClass. To move a claim, copy or restore its data into a new one.

Avoid stacking two replication layers without a reason. Services that keep
their data on Longhorn run one application replica unless they need
application-level availability.

## Data that can be fetched again

Data an app can download or rebuild (model weights and caches, re-pullable
datasets) doesn't belong on Longhorn when one pod uses it. Give that pod an
`emptyDir` with a `sizeLimit`. Longhorn copies a volume's only replica to
another node before that node can drain, so a single-replica cache adds its
full size to every Talos upgrade and reboot. Use `longhorn-single` for such
data that several pods share (`ReadWriteMany`), and for Prometheus,
Alertmanager and Loki, whose history is fine to lose with a node.

Two existing claims of this kind name `longhorn` but run at one replica, set
on the Longhorn `Volume`:

- `opendiagnostics-weights-cache`: weights fetched from the
  `opendiagnostics-weights` bucket.
- `orion-frames`: the last 6 hours of NEXRAD radar frames, shared
  `ReadWriteMany` by the API and the ingester.

They stay in the `default` recurring-job group, so they take daily snapshots.
The replica count lives in the cluster, not in Git. A volume recreated from a
PVC that names `longhorn` comes back at three replicas, so set it again:

```bash
kubectl -n longhorn-system patch volumes.longhorn.io <pv-name> \
	--type merge -p '{"spec":{"numberOfReplicas":1}}'
```

A single-replica volume has no second copy. If its node is lost, the app
waits for the node, or for its PVC to be recreated and the data downloaded
again. A drain is safe: `nodeDrainPolicy` moves the only replica first. Don't
lower the replica count of data you can't afford to lose.

## Recurring jobs

Recurring jobs run against groups. A volume joins a group through a
`recurring-job-group.longhorn.io/<group>: enabled` label on its PVC. Longhorn
never copies that label from the PVC, so the `volume-groups` CronJob does it
hourly. Once a PVC names any group, its groups become the volume's groups, and
the volume leaves `default`. A PVC with no group labels stays in `default`.

| Group | Jobs (UTC) |
| --- | --- |
| `default` | Snapshot daily at 02:15, keeping three. Filesystem trim Sundays at 04:15. |
| `weekly-backup` | Backup to the NAS Sundays at 03:00, keeping two. |
| `rolling` | Delete every snapshot hourly at :45. Filesystem trim daily at 05:30. |

Volumes in `weekly-backup` also name `default`, so they keep their daily snapshots.
Use `rolling` for a volume that should keep no snapshots: one whose data is
backed up another way or can be fetched again.

Snapshots stay inside Longhorn. They help with short-term rollback but don't
survive the loss of the cluster or its storage nodes. The NAS backup target is
outside the cluster for that reason. SeaweedFS runs on Longhorn, so using it as
Longhorn's backup target would back the cluster up onto itself.
[Backup and recovery](backups.md) covers what goes to the NAS.

## Verification

```bash
kubectl get storageclass
kubectl -n longhorn-system get pods
kubectl -n longhorn-system get recurringjobs.longhorn.io
kubectl -n longhorn-system get backuptargets.longhorn.io
kubectl -n longhorn-system get volumes.longhorn.io
kubectl -n longhorn-system get nodes.longhorn.io
kubectl get persistentvolumeclaims -A
kubectl get persistentvolumes
```

Use the Longhorn UI or its Kubernetes resources to inspect replica placement,
disk capacity, degraded volumes, snapshot runs, and backup health. A node label
controls only the creation of a default disk. Removing the label doesn't remove
an existing Longhorn disk. Drain and evict replicas in Longhorn before removing
an unwanted disk from a node.
