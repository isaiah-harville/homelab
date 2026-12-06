locals {
  cluster_name  = "homelab"
  talos_version = "1.14.7"
  # Omni rejects changing Talos and Kubernetes in one update. Bump one, let
  # the rollout finish, then the other.
  k8s_version = "1.37.3"

  patch_dir = "${path.module}/../../talos/omni/patches"
  control_plane_nodes = [
    "4c4c4544-0030-5910-805a-c6c04f503133",
    "4c4c4544-0039-4210-8046-b8c04f314a33",
    "4c4c4544-0052-3610-8039-cac04f484733",
  ]
  worker_nodes = [
    "9ba21500-a881-11e5-ae5a-d524518f0c00",
    "4c4c4544-0059-3710-8032-c3c04f573233", # i5-9500T, 8 GB, 256 GB NVMe
  ]
  otbr_nodes = [
    "9ba21500-a881-11e5-ae5a-d524518f0c00", # thinkcentre-01
  ]

  install_patch = {
    "4c4c4544-0030-5910-805a-c6c04f503133" = { file = "install-type-nvme.yaml", name = "install-nvme" }
    "4c4c4544-0039-4210-8046-b8c04f314a33" = { file = "install-le400gb.yaml", name = "install-256" }
    "4c4c4544-0052-3610-8039-cac04f484733" = { file = "install-ge100gb.yaml", name = "install-single" }
    "9ba21500-a881-11e5-ae5a-d524518f0c00" = { file = "install-ge100gb.yaml", name = "install-single" }
    "4c4c4544-0059-3710-8032-c3c04f573233" = { file = "install-ge100gb.yaml", name = "install-single" }
  }

  dedicated_storage_nodes = [
    "4c4c4544-0030-5910-805a-c6c04f503133",
    "4c4c4544-0039-4210-8046-b8c04f314a33",
  ]
  root_storage_nodes = [
    "4c4c4544-0052-3610-8039-cac04f484733",
    "9ba21500-a881-11e5-ae5a-d524518f0c00",
    "4c4c4544-0059-3710-8032-c3c04f573233",
  ]
  storage_nodes = concat(local.dedicated_storage_nodes, local.root_storage_nodes)

  gpu_nodes = [
    "4c4c4544-0030-5910-805a-c6c04f503133",
    "4c4c4544-0039-4210-8046-b8c04f314a33",
  ]

  base_extensions = [
    "siderolabs/iscsi-tools",
    "siderolabs/util-linux-tools",
  ]
  # The two 64GB GPU nodes also host Kata microVMs (claude-code).
  gpu_extensions = concat(local.base_extensions, [
    "siderolabs/nonfree-kmod-nvidia-production",
    "siderolabs/nvidia-container-toolkit-production",
    "siderolabs/kata-containers",
  ])
}
