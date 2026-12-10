variable "k8s_flavor" {
  description = "Flavor of the k8s node"
  type        = string
  default     = "r3-64"
}

variable "compute_flavor" {
  description = "Flavor of the compute nodes"
  type        = string
  default     = "r3-64"
}

variable "network_flavor" {
  description = "Flavor of the network nodes"
  type        = string
  default     = "r3-64"
}

variable "baremetal_count" {
  description = "Number of instances acting as Ironic bare metal nodes"
  type        = number
  default     = 0
}

variable "baremetal_flavor" {
  description = "Flavor of the bare metal nodes (the Ironic agent ramdisk needs at least 4GB of RAM)"
  type        = string
  default     = "r3-64"
}

variable "baremetal_firmware" {
  description = "Firmware of the bare metal nodes: bios or uefi, set by the image they are created from"
  type        = string
  default     = "uefi"
  validation {
    condition     = contains(["bios", "uefi"], var.baremetal_firmware)
    error_message = "baremetal_firmware must be bios or uefi."
  }
}

variable "public_keys" {
  description = "SSH public keys allowed to log in as root on every node"
  type        = list(string)

  validation {
    condition     = length(var.public_keys) > 0
    error_message = "public_keys needs at least one key."
  }
}
