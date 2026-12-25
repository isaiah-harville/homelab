resource "omni_config_patch" "allow_scheduling" {
  name    = "allow-scheduling"
  cluster = omni_cluster.homelab.name
  weight  = 200
  data    = file("${local.patch_dir}/allow-scheduling.yaml")
}

resource "omni_config_patch" "flannel_network_policies" {
  name    = "flannel-network-policies"
  cluster = omni_cluster.homelab.name
  weight  = 201
  data    = file("${local.patch_dir}/flannel-network-policies.yaml")
}

resource "omni_config_patch" "controlplane_vip" {
  name    = "controlplane-vip"
  cluster = omni_cluster.homelab.name
  weight  = 400
  selector = {
    machine_set = omni_machine_set.control_plane.id
  }
  data = file("${local.patch_dir}/controlplane-vip.yaml")
}

resource "omni_config_patch" "kubernetes_oidc" {
  name    = "kubernetes-oidc"
  cluster = omni_cluster.homelab.name
  weight  = 401
  selector = {
    machine_set = omni_machine_set.control_plane.id
  }
  data = file("${local.patch_dir}/kubernetes-oidc.yaml")
}

resource "omni_config_patch" "install" {
  for_each = local.install_patch

  name    = each.value.name
  cluster = omni_cluster.homelab.name
  weight  = 400
  selector = {
    cluster_machine = each.key
  }
  data = file("${local.patch_dir}/${each.value.file}")
}

resource "omni_config_patch" "longhorn_disk" {
  for_each = toset(local.dedicated_storage_nodes)

  name    = "longhorn-disk"
  cluster = omni_cluster.homelab.name
  weight  = 401
  selector = {
    cluster_machine = each.value
  }
  data = file("${local.patch_dir}/longhorn-disk.yaml")
}

resource "omni_config_patch" "longhorn_root_disk" {
  for_each = toset(local.root_storage_nodes)

  name    = "longhorn-root-disk"
  cluster = omni_cluster.homelab.name
  weight  = 401
  selector = {
    cluster_machine = each.value
  }
  data = file("${local.patch_dir}/longhorn-root-disk.yaml")
}

resource "omni_config_patch" "longhorn_storage_node" {
  for_each = toset(local.storage_nodes)

  name    = "longhorn-storage-node"
  cluster = omni_cluster.homelab.name
  weight  = 402
  selector = {
    cluster_machine = each.value
  }
  data = file("${local.patch_dir}/longhorn-storage-node.yaml")
}

resource "omni_config_patch" "otbr_host" {
  for_each = toset(local.otbr_nodes)

  name    = "otbr-host"
  cluster = omni_cluster.homelab.name
  weight  = 403
  selector = {
    cluster_machine = each.value
  }
  data = file("${local.patch_dir}/otbr-host.yaml")
}

resource "omni_config_patch" "nvidia_gpu" {
  for_each = toset(local.gpu_nodes)

  name    = "nvidia-gpu"
  cluster = omni_cluster.homelab.name
  weight  = 403
  selector = {
    cluster_machine = each.value
  }
  data = file("${local.patch_dir}/nvidia-gpu.yaml")
}

resource "omni_config_patch" "hostname" {
  for_each = local.pinned_hostnames

  name    = "hostname"
  cluster = omni_cluster.homelab.name
  weight  = 404
  selector = {
    cluster_machine = each.key
  }
  data = file("${local.patch_dir}/hostname-${each.value}.yaml")
}
