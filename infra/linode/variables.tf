variable "label" {
  description = "Name of the server in the Linode console."
  type        = string
  default     = "ops-ams"
}

variable "region" {
  description = "Linode region. Amsterdam: a different city than the Oracle host (Frankfurt)."
  type        = string
  default     = "nl-ams"
}

variable "type" {
  description = "Linode plan (g6-standard-4: 4 vCPU, 8 GB RAM, 160 GB disk)."
  type        = string
  default     = "g6-standard-4"
}

variable "image" {
  description = "OS image, the same release as the Oracle host and the app container."
  type        = string
  default     = "linode/ubuntu22.04"
}

variable "oracle_ip" {
  description = "Public IPv4 of the Oracle host. Only it may use SSH and WireGuard."
  type        = string
  default     = "130.61.33.223"
}

variable "admin_cidrs" {
  description = "Extra networks allowed to SSH (for example your home IP as x.x.x.x/32)."
  type        = list(string)
  default     = []
}

variable "wg_port" {
  description = "WireGuard UDP port on the Linode."
  type        = number
  default     = 51820
}
