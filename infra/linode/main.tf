# Second server of the project: Linode in Amsterdam.
# Long-lived: final/destroy.sh keeps it, final/destroy.sh --all removes it.
# It holds the offsite backups, the warm standby of Vikunja and the monitoring.
# Everything on it is configured by Ansible (../../final/ansible).

locals {
  # The only IPv4 of the server (no private IP is requested).
  ip = tolist(linode_instance.ops.ipv4)[0]
}

# ---------------------------------------------------------------- SSH access
resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "local_sensitive_file" "ssh_private_key" {
  filename        = "${path.module}/linode_ed25519"
  content         = tls_private_key.ssh.private_key_openssh
  file_permission = "0600"
}

# -------------------------------------------------------------------- Server
resource "linode_instance" "ops" {
  label  = var.label
  region = var.region
  type   = var.type
  image  = var.image
  tags   = ["sis6", "managed-by-opentofu"]

  # Root gets the key only until cloud-init has created the admin user and
  # disabled root login over SSH.
  authorized_keys = [trimspace(tls_private_key.ssh.public_key_openssh)]

  metadata {
    user_data = base64encode(templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
      ssh_key = trimspace(tls_private_key.ssh.public_key_openssh)
    }))
  }
}

# ------------------------------------------------------------ Cloud Firewall
# Filter in front of the server, before ufw: default drop, SSH and WireGuard
# only from the Oracle host, web open for the standby site and Let's Encrypt.
resource "linode_firewall" "ops" {
  label           = "${var.label}-fw"
  inbound_policy  = "DROP"
  outbound_policy = "ACCEPT"
  linodes         = [linode_instance.ops.id]

  inbound {
    label    = "ssh-oracle-admin"
    action   = "ACCEPT"
    protocol = "TCP"
    ports    = "22"
    ipv4     = concat(["${var.oracle_ip}/32"], var.admin_cidrs)
  }

  inbound {
    label    = "wireguard-oracle"
    action   = "ACCEPT"
    protocol = "UDP"
    ports    = tostring(var.wg_port)
    ipv4     = ["${var.oracle_ip}/32"]
  }

  inbound {
    label    = "web"
    action   = "ACCEPT"
    protocol = "TCP"
    ports    = "80,443"
    ipv4     = ["0.0.0.0/0"]
    ipv6     = ["::/0"]
  }

  inbound {
    label    = "icmp"
    action   = "ACCEPT"
    protocol = "ICMP"
    ipv4     = ["0.0.0.0/0"]
  }
}

# ---------------------------------------------------------- Ansible handoff
resource "local_file" "inventory" {
  filename        = "${path.module}/inventory.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/inventory.ini.tftpl", {
    ip       = local.ip
    key_path = abspath(local_sensitive_file.ssh_private_key.filename)
    wg_port  = var.wg_port
  })
}

# Ansible starts only when SSH answers and cloud-init has finished.
resource "terraform_data" "wait_ready" {
  triggers_replace = [linode_instance.ops.id]

  provisioner "local-exec" {
    command     = <<-EOT
      set -e
      for i in $(seq 1 60); do
        ssh -i ${local_sensitive_file.ssh_private_key.filename} -o BatchMode=yes \
            -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 \
            ubuntu@${local.ip} 'cloud-init status --wait >/dev/null; echo ready' && exit 0
        sleep 5
      done
      echo "Linode did not become ready" >&2; exit 1
    EOT
    interpreter = ["/bin/bash", "-c"]
  }
}
