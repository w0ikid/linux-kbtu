variable "prefix" {
  description = "Name prefix of every LXD object. Change it to build a second, independent copy."
  type        = string
  default     = "sis5"
}

variable "app_image" {
  description = "Docker Hub image that runs on the app VMs."
  type        = string
  default     = "w0ikid/sis5-hello:1.0"
}

variable "app_count" {
  description = "Number of application VMs behind the proxy."
  type        = number
  default     = 2
}

variable "os_image" {
  description = "Base OS image for every VM (LXD remote:alias)."
  type        = string
  default     = "ubuntu:22.04"
}

variable "network_cidr" {
  description = "IPv4 subnet of the private bridge. The bridge takes .1, VMs take fixed addresses."
  type        = string
  default     = "10.55.5.0/24"
}

variable "storage_pool" {
  description = "Existing LXD storage pool (btrfs, created by lxd init in SIS4)."
  type        = string
  default     = "default"
}

variable "app_resources" {
  description = "Limits of one app VM."
  type = object({
    cpu    = number
    memory = string
    disk   = string
  })
  default = { cpu = 1, memory = "768MiB", disk = "6GiB" }
}

variable "proxy_resources" {
  description = "Limits of the proxy VM."
  type = object({
    cpu    = number
    memory = string
    disk   = string
  })
  default = { cpu = 1, memory = "512MiB", disk = "3GiB" }
}

variable "proxy_host_port" {
  description = "Port on the Oracle host loopback that is forwarded to the proxy VM port 80."
  type        = number
  default     = 8095
}
