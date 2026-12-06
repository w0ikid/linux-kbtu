variable "prefix" {
  description = "Name prefix of every LXD object of the project."
  type        = string
  default     = "sis6"
}

variable "os_image" {
  description = "Base OS image of the VM (LXD remote:alias)."
  type        = string
  default     = "ubuntu:22.04"
}

variable "network_cidr" {
  description = "IPv4 subnet of the private bridge. The bridge takes .1, the app VM takes .10."
  type        = string
  default     = "10.66.6.0/24"
}

variable "storage_pool" {
  description = "Existing LXD storage pool."
  type        = string
  default     = "default"
}

variable "app_resources" {
  description = "Limits of the application VM."
  type = object({
    cpu    = number
    memory = string
    disk   = string
  })
  default = { cpu = 2, memory = "2GiB", disk = "10GiB" }
}

variable "public_host" {
  description = "Public hostname served by the edge Caddy on the Oracle host."
  type        = string
  default     = "vikunja.130.61.33.223.sslip.io"
}
