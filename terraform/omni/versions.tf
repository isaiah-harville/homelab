terraform {
  required_version = ">= 1.6.0"

  required_providers {
    omni = {
      source  = "siderolabs/omni"
      version = "0.1.0"
    }
  }

  backend "kubernetes" {
    secret_suffix = "omni-homelab"
    namespace     = "arc-runners"
  }
}
