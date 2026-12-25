resource "omni_cluster" "homelab" {
  name               = local.cluster_name
  talos_version      = local.talos_version
  kubernetes_version = local.k8s_version
}

resource "omni_machine_set" "control_plane" {
  cluster = omni_cluster.homelab.name
  role    = "controlplane"

  update_strategy = {
    type            = "Rolling"
    max_parallelism = 1
  }
  upgrade_strategy = {
    type            = "Rolling"
    max_parallelism = 1
  }
}

resource "omni_machine_set_node" "control_plane" {
  for_each = toset(local.control_plane_nodes)

  cluster     = omni_cluster.homelab.name
  machine_set = omni_machine_set.control_plane.id
  machine_id  = each.value

  depends_on = [
    omni_config_patch.allow_scheduling,
    omni_config_patch.flannel_network_policies,
    omni_config_patch.controlplane_vip,
    omni_config_patch.kubernetes_oidc,
    omni_config_patch.install,
    omni_config_patch.longhorn_disk,
    omni_config_patch.longhorn_root_disk,
    omni_config_patch.longhorn_storage_node,
    omni_config_patch.otbr_host,
    omni_config_patch.nvidia_gpu,
    omni_config_patch.hostname,
    omni_machine_extensions.base,
    omni_machine_extensions.gpu,
  ]
}

resource "omni_machine_set" "workers" {
  cluster = omni_cluster.homelab.name
  role    = "workers"

  update_strategy = {
    type            = "Rolling"
    max_parallelism = 1
  }
  upgrade_strategy = {
    type            = "Rolling"
    max_parallelism = 1
  }
}

resource "omni_machine_set_node" "workers" {
  for_each = toset(local.worker_nodes)

  cluster     = omni_cluster.homelab.name
  machine_set = omni_machine_set.workers.id
  machine_id  = each.value

  depends_on = [
    omni_config_patch.allow_scheduling,
    omni_config_patch.flannel_network_policies,
    omni_config_patch.controlplane_vip,
    omni_config_patch.kubernetes_oidc,
    omni_config_patch.install,
    omni_config_patch.longhorn_disk,
    omni_config_patch.longhorn_root_disk,
    omni_config_patch.longhorn_storage_node,
    omni_config_patch.otbr_host,
    omni_config_patch.nvidia_gpu,
    omni_config_patch.hostname,
    omni_machine_extensions.base,
    omni_machine_extensions.gpu,
  ]
}
