output "network" {
  value = {
    bridge  = lxd_network.bridge.name
    gateway = local.gateway
    cidr    = var.network_cidr
  }
}

output "app_vm" {
  value = { (lxd_instance.app.name) = local.app_ip }
}

output "url" {
  value = "https://${var.public_host}/"
}

output "ssh_example" {
  value = "ssh -i ${abspath(local_sensitive_file.ssh_private_key.filename)} ubuntu@${local.app_ip}"
}
