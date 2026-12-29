# Inputs of the Windows Server 2012 R2 build. scripts/build.sh sets most of
# them; they can also be passed with -var or a .pkrvars.hcl file.

variable "iso_path" {
  type        = string
  description = "Windows Server 2012 R2 x64 DVD with Update (KB2919355), evaluation or retail."
}

variable "iso_checksum" {
  type        = string
  default     = "none"
  description = "Checksum of the ISO (for example sha256:...). scripts/build.sh passes the sha256 it computed."
}

variable "setup_dir" {
  type        = string
  description = "Directory assembled by scripts/build.sh, burnt as the OIC_SETUP CD."
}

variable "edition" {
  type        = string
  default     = "standard"
  description = "standard or datacenter (Server with a GUI), or one of them with -core (Server Core)."
  validation {
    condition     = contains(["standard", "datacenter", "standard-core", "datacenter-core"], var.edition)
    error_message = "The edition must be standard, datacenter, standard-core or datacenter-core."
  }
}

variable "firmware" {
  type        = string
  default     = "bios"
  description = "bios (i440fx) or uefi (q35 and OVMF, without Secure Boot)."
  validation {
    condition     = contains(["bios", "uefi"], var.firmware)
    error_message = "The firmware must be bios or uefi."
  }
}

variable "ovmf_code" {
  type        = string
  default     = "/usr/share/OVMF/OVMF_CODE_4M.fd"
  description = "OVMF code (UEFI only). scripts/build.sh finds it."
}

variable "ovmf_vars" {
  type        = string
  default     = "/usr/share/OVMF/OVMF_VARS_4M.fd"
  description = "OVMF variables template (UEFI only). scripts/build.sh finds it."
}

variable "image_name" {
  type        = string
  default     = ""
  description = "Name of the image inside sources/install.wim. Empty derives it from edition (\"Windows Server 2012 R2 SERVERSTANDARD\", ...)."
}

variable "build_password" {
  type        = string
  sensitive   = true
  description = "Administrator password during the build only. Cloudbase-Init replaces it at first boot."
}

variable "ui_language" {
  type        = string
  default     = "en-US"
  description = "Setup and system language (the DVD must contain it)."
}

variable "time_zone" {
  type        = string
  default     = "UTC"
  description = "Windows time zone id."
}

variable "disk_size" {
  type        = string
  default     = "40G"
  description = "Build disk. Cloudbase-Init extends C: to the flavor disk at first boot."
}

variable "cpus" {
  type    = number
  default = 2
}

variable "memory" {
  type        = number
  default     = 4096
  description = "MiB."
}

variable "headless" {
  type        = bool
  default     = true
  description = "false shows the VM console (needs a display)."
}

variable "qemu_binary" {
  type    = string
  default = "qemu-system-x86_64"
}

variable "output_dir" {
  type        = string
  default     = ""
  description = "Where the image is written. Empty means output/ in the repository."
}

variable "qmp_socket" {
  type        = string
  default     = ""
  description = "Path of a QMP socket for the build VM (CI screenshots). Empty disables QMP."
}

variable "serial_log" {
  type        = string
  default     = ""
  description = "File receiving the first serial port of the build VM (progress of setup\\oic\\setup.cmd). Empty disables it."
}

variable "shutdown_timeout" {
  type        = string
  default     = "4h"
  description = "How long Packer waits for the VM to power itself off at the end of the in-guest setup."
}
