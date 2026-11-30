locals {
  gateway   = cidrhost(var.network_cidr, 1)
  prefixlen = split("/", var.network_cidr)[1]
  proxy_ip  = cidrhost(var.network_cidr, 10)
  # app-1 -> .11, app-2 -> .12, ...
  apps = {
    for i in range(1, var.app_count + 1) :
    format("%s-app-%d", var.prefix, i) => cidrhost(var.network_cidr, 10 + i)
  }
  ssh_public_key = trimspace(tls_private_key.ssh.public_key_openssh)
}

# ---------------------------------------------------------------- SSH access
# One key pair for all VMs. The private key stays next to the state file
# (git-ignored) and is used by Ansible/ssh to reach the VMs.
resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "local_sensitive_file" "ssh_private_key" {
  filename        = "${path.module}/${var.prefix}_ed25519"
  content         = tls_private_key.ssh.private_key_openssh
  file_permission = "0600"
}

# ------------------------------------------------------------------ OS image
# Ubuntu 22.04 cloud image, copied once into the local image store.
resource "lxd_image" "ubuntu" {
  source_image = {
    image = var.os_image
    type  = "container"
  }
}

# ------------------------------------------------------------------- Network
# Private NAT bridge, separate from lxdbr0 that SIS4 uses.
resource "lxd_network" "bridge" {
  name        = "${var.prefix}br0"
  type        = "bridge"
  description = "SIS5 private network (managed by OpenTofu)"

  config = {
    "ipv4.address"     = "${local.gateway}/${local.prefixlen}"
    "ipv4.nat"         = "true"
    "ipv4.dhcp.ranges" = "${cidrhost(var.network_cidr, 100)}-${cidrhost(var.network_cidr, 200)}"
    "ipv6.address"     = "none"
    "dns.domain"       = "${var.prefix}.lan"
  }
}

# Docker on the host sets the FORWARD policy to DROP and the Oracle image
# rejects unknown INPUT, so traffic of the new bridge must be allowed
# (same runtime rules as sis4/test/create_test_vm.sh). Removed on destroy.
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
# Settings shared by every SIS5 VM: nesting for Docker, autostart,
# NIC on the private bridge and a root disk on the btrfs pool.
resource "lxd_profile" "base" {
  name        = "${var.prefix}-base"
  description = "SIS5 common VM settings (managed by OpenTofu)"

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

# ------------------------------------------------------------- Data volume
# Separate custom volume for proxy logs: it lives outside the VM root disk,
# so logs survive when the proxy VM is replaced.
resource "lxd_storage_volume" "proxy_logs" {
  name         = "${var.prefix}-proxy-logs"
  pool         = var.storage_pool
  content_type = "filesystem"
  config = {
    size = "1GiB"
  }
}

# ------------------------------------------------------------------ App VMs
resource "lxd_instance" "app" {
  for_each = local.apps

  name        = each.key
  description = "SIS5 app VM running ${var.app_image}"
  image       = lxd_image.ubuntu.fingerprint
  type        = "container"
  profiles    = [lxd_profile.base.name]

  config = {
    "limits.cpu"    = tostring(var.app_resources.cpu)
    "limits.memory" = var.app_resources.memory
    "user.user-data" = templatefile("${path.module}/templates/app.cloud-init.yaml.tftpl", {
      ssh_key   = local.ssh_public_key
      app_image = var.app_image
    })
  }

  # Fixed address and root disk size (override of the profile devices).
  device {
    name = "eth0"
    type = "nic"
    properties = {
      network        = lxd_network.bridge.name
      name           = "eth0"
      "ipv4.address" = each.value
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

  wait_for {
    type = "ipv4"
    nic  = "eth0"
  }

  # Block until cloud-init has installed Docker and the app answers.
  execs = {
    "wait_app" = {
      command       = ["/bin/sh", "-c", "cloud-init status --wait >/dev/null; for i in $(seq 1 90); do curl -sf http://127.0.0.1:8080/healthz && exit 0; sleep 2; done; exit 1"]
      trigger       = "once"
      fail_on_error = true
    }
  }

  depends_on = [terraform_data.host_firewall]
}

# ------------------------------------------------------------------ Proxy VM
resource "lxd_instance" "proxy" {
  name        = "${var.prefix}-proxy"
  description = "SIS5 nginx load balancer in front of the app VMs"
  image       = lxd_image.ubuntu.fingerprint
  type        = "container"
  profiles    = [lxd_profile.base.name]

  config = {
    "limits.cpu"    = tostring(var.proxy_resources.cpu)
    "limits.memory" = var.proxy_resources.memory
    "user.user-data" = templatefile("${path.module}/templates/proxy.cloud-init.yaml.tftpl", {
      ssh_key  = local.ssh_public_key
      backends = values(local.apps)
    })
  }

  device {
    name = "eth0"
    type = "nic"
    properties = {
      network        = lxd_network.bridge.name
      name           = "eth0"
      "ipv4.address" = local.proxy_ip
    }
  }

  device {
    name = "root"
    type = "disk"
    properties = {
      pool = var.storage_pool
      path = "/"
      size = var.proxy_resources.disk
    }
  }

  device {
    name = "logs"
    type = "disk"
    properties = {
      pool   = var.storage_pool
      source = lxd_storage_volume.proxy_logs.name
      path   = "/var/log/nginx"
    }
  }

  # Host 127.0.0.1:<proxy_host_port> -> proxy VM :80. Only on loopback,
  # so the port is not reachable from the Internet.
  device {
    name = "http"
    type = "proxy"
    properties = {
      listen  = "tcp:127.0.0.1:${var.proxy_host_port}"
      connect = "tcp:127.0.0.1:80"
    }
  }

  wait_for {
    type = "ipv4"
    nic  = "eth0"
  }

  execs = {
    "wait_nginx" = {
      command       = ["/bin/sh", "-c", "cloud-init status --wait >/dev/null; for i in $(seq 1 60); do curl -sf http://127.0.0.1/healthz && exit 0; sleep 2; done; exit 1"]
      trigger       = "once"
      fail_on_error = true
    }
  }

  # nginx only starts cleanly when the backends already exist.
  depends_on = [lxd_instance.app]
}

# ---------------------------------------------------------- Ansible handoff
resource "local_file" "inventory" {
  filename        = "${path.module}/inventory.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/inventory.ini.tftpl", {
    apps     = local.apps
    proxy    = { (lxd_instance.proxy.name) = local.proxy_ip }
    key_path = abspath(local_sensitive_file.ssh_private_key.filename)
  })
}
