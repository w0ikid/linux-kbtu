terraform {
  required_version = ">= 1.8"

  required_providers {
    lxd = {
      source  = "terraform-lxd/lxd"
      version = "~> 3.1"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# OpenTofu runs on the Oracle host itself and talks to LXD through the local
# unix socket (user "ubuntu" is in the "lxd" group, so no sudo is needed).
provider "lxd" {
  default_remote = "local"

  remote {
    name    = "local"
    address = "unix://"
  }

  # Public image server for the Ubuntu cloud images ("ubuntu:22.04").
  remote {
    name     = "ubuntu"
    address  = "https://cloud-images.ubuntu.com/releases"
    protocol = "simplestreams"
  }
}
