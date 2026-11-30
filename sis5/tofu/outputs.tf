output "network" {
  value = {
    bridge  = lxd_network.bridge.name
    gateway = local.gateway
    cidr    = var.network_cidr
  }
}

output "image_fingerprint" {
  value = lxd_image.ubuntu.fingerprint
}

output "app_vms" {
  # Fixed eth0 addresses (ipv4_address of the instance may report docker0).
  value = local.apps
}

output "proxy_vm" {
  value = { (lxd_instance.proxy.name) = local.proxy_ip }
}

output "url" {
  description = "Load-balanced app, from the Oracle host."
  value       = "http://127.0.0.1:${var.proxy_host_port}/"
}

output "ssh_example" {
  value = "ssh -i ${abspath(local_sensitive_file.ssh_private_key.filename)} ubuntu@${local.proxy_ip}"
}
