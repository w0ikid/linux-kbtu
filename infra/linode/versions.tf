terraform {
  required_version = ">= 1.8"

  required_providers {
    linode = {
      source  = "linode/linode"
      version = "~> 3.0"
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

# The API token comes from the LINODE_TOKEN environment variable
# (~/.config/linux-kbtu/linode.env on the Oracle host), never from a file in git.
provider "linode" {}
