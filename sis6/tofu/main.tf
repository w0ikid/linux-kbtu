# SIS6 final project: infrastructure layer.
# Creates the private network, the container profile and the application container.
# Everything inside the container is configured by Ansible (../ansible).

locals {
  gateway   = cidrhost(var.network_cidr, 1)
  prefixlen = split("/", var.network_cidr)[1]
  app_name  = "${var.prefix}-app"
  app_ip    = cidrhost(var.network_cidr, 10)
}

# ---------------------------------------------------------------- SSH access
# Key pair for Ansible. The private key stays next to the state (git-ignored).
resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "local_sensitive_file" "ssh_private_key" {
  filename        = "${path.module}/${var.prefix}_ed25519"
  content         = tls_private_key.ssh.private_key_openssh
  file_permission = "0600"
}

# ------------------------------------------------------------------ OS image
resource "lxd_image" "ubuntu" {
  source_image = {
    image = var.os_image
    type  = "container"
  }
}

# ------------------------------------------------------------------- Network
# Private NAT bridge. The container is not reachable from the Internet directly:
# only the edge proxy on the Oracle host talks to it.
resource "lxd_network" "bridge" {
  name        = "${var.prefix}br0"
  type        = "bridge"
  description = "SIS6 private network (managed by OpenTofu)"

  config = {
    "ipv4.address"     = "${local.gateway}/${local.prefixlen}"
    "ipv4.nat"         = "true"
    "ipv4.dhcp.ranges" = "${cidrhost(var.network_cidr, 100)}-${cidrhost(var.network_cidr, 200)}"
    "ipv6.address"     = "none"
    "dns.domain"       = "${var.prefix}.lan"
  }
}

# Docker on the host sets FORWARD to DROP and the Oracle image rejects
# unknown INPUT, so the bridge traffic is allowed explicitly. Removed on destroy.
resource "terraform_data" "host_firewall" {
  input = lxd_network.bridge.name

  provisioner "local-exec" {
    command     = <<-EOT
      set -e
      BR=${self.input}
      sudo iptables -C DOCKER-USER -i $BR -j ACCEPT 2>/dev/null || sudo iptables -I DOCKER-USER -i $BR -j ACCEPT
      sudo iptables -C DOCKER-USER -o $BR -j ACCEPT 2>/dev/null || sudo iptables -I DOCKER-USER -o $BR -j ACCEPT
      sudo iptables -C INPUT -i $BR -j ACCEPT 2>/dev/null || sudo iptables -I INPUT 1 -i $BR -j ACCEPT
    EOT
    interpreter = ["/bin/bash", "-c"]
  }

  provisioner "local-exec" {
    when        = destroy
    command     = <<-EOT
      BR=${self.input}
      sudo iptables -D DOCKER-USER -i $BR -j ACCEPT 2>/dev/null || true
      sudo iptables -D DOCKER-USER -o $BR -j ACCEPT 2>/dev/null || true
      sudo iptables -D INPUT -i $BR -j ACCEPT 2>/dev/null || true
    EOT
    interpreter = ["/bin/bash", "-c"]
  }
}

# ------------------------------------------------------------------- Profile
resource "lxd_profile" "base" {
  name        = "${var.prefix}-base"
  description = "SIS6 common VM settings (managed by OpenTofu)"

  config = {
    "boot.autostart"                       = "true"
    "security.nesting"                     = "true"
    "security.syscalls.intercept.mknod"    = "true"
    "security.syscalls.intercept.setxattr" = "true"
  }

  device {
    name = "eth0"
    type = "nic"
    properties = {
      network = lxd_network.bridge.name
      name    = "eth0"
    }
  }

  device {
    name = "root"
    type = "disk"
    properties = {
      pool = var.storage_pool
      path = "/"
    }
  }
}

# ------------------------------------------------------------- Backup volume
# Custom volume for database dumps, separate from the container root disk.
resource "lxd_storage_volume" "backups" {
  name         = "${var.prefix}-backups"
  pool         = var.storage_pool
  content_type = "filesystem"
  config = {
    size = "2GiB"
  }
}

# -------------------------------------------------------------------- App container
resource "lxd_instance" "app" {
  name        = local.app_name
  description = "SIS6 Vikunja host (configured by Ansible)"
  image       = lxd_image.ubuntu.fingerprint
  type        = "container"
  profiles    = [lxd_profile.base.name]

  config = {
    "limits.cpu"    = tostring(var.app_resources.cpu)
    "limits.memory" = var.app_resources.memory
    "user.user-data" = templatefile("${path.module}/templates/app.cloud-init.yaml.tftpl", {
      ssh_key = trimspace(tls_private_key.ssh.public_key_openssh)
    })
  }

  device {
    name = "eth0"
    type = "nic"
    properties = {
      network        = lxd_network.bridge.name
      name           = "eth0"
      "ipv4.address" = local.app_ip
    }
  }

  device {
    name = "root"
    type = "disk"
    properties = {
      pool = var.storage_pool
      path = "/"
      size = var.app_resources.disk
    }
  }

  device {
    name = "backups"
    type = "disk"
    properties = {
      pool   = var.storage_pool
      source = lxd_storage_volume.backups.name
      path   = "/var/backups/vikunja"
    }
  }

  wait_for {
    type = "ipv4"
    nic  = "eth0"
  }

  # Block until cloud-init has put the SSH key in place.
  execs = {
    "wait_cloud_init" = {
      command       = ["/bin/sh", "-c", "cloud-init status --wait >/dev/null; test -s /home/ubuntu/.ssh/authorized_keys"]
      trigger       = "once"
      fail_on_error = true
    }
  }

  depends_on = [terraform_data.host_firewall]
}

# ---------------------------------------------------------- Ansible handoff
resource "local_file" "inventory" {
  filename        = "${path.module}/inventory.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/inventory.ini.tftpl", {
    app_name    = local.app_name
    app_ip      = local.app_ip
    key_path    = abspath(local_sensitive_file.ssh_private_key.filename)
    public_host = var.public_host
  })
}
