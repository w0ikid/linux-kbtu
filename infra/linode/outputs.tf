output "ip" {
  value = local.ip
}

output "standby_url" {
  value = "https://vikunja-standby.${local.ip}.sslip.io/"
}

output "monitoring_url" {
  value = "https://monitor.${local.ip}.sslip.io/"
}

output "ssh_example" {
  value = "ssh -i ${abspath(local_sensitive_file.ssh_private_key.filename)} ubuntu@${local.ip}"
}
