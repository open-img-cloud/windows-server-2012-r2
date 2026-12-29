# Windows Server 2012 R2 (patched to October 2023) cloud image for OpenStack
# and Proxmox, BIOS or UEFI, built on Linux with QEMU/KVM.
#
# Packer does not talk to the VM at all (communicator "none"), as for
# Windows Server 2008 R2. Everything runs inside the guest from the
# OIC_SETUP CD:
#   Windows Setup (autounattend.xml.pkrtpl, VirtIO storage driver from the
#   floppy) -> first logon registers setup\oic\setup.cmd as a startup task
#   -> servicing stack, October 2023 rollup (one reboot each) -> component
#   store cleanup -> QEMU guest agent and Cloudbase-Init -> cleanup ->
#   sysprep /generalize /oobe /shutdown.
# Packer waits for the VM to power off, then compresses the disk.
# Progress is written to the first serial port (serial_log).
#
# Entry point: scripts/build.sh (it assembles the setup CD).

packer {
  required_version = ">= 1.10.0"
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.8"
    }
  }
}

locals {
  uefi = var.firmware == "uefi"

  # Image names inside sources/install.wim. By name rather than by index:
  # a DVD with another layout stops Windows Setup instead of installing the
  # wrong edition.
  edition_name = {
    "standard"        = "SERVERSTANDARD"
    "datacenter"      = "SERVERDATACENTER"
    "standard-core"   = "SERVERSTANDARDCORE"
    "datacenter-core" = "SERVERDATACENTERCORE"
  }
  image_name = var.image_name != "" ? var.image_name : "Windows Server 2012 R2 ${local.edition_name[var.edition]}"

  vm_name    = "windows-server-2012-r2-${var.edition}-${var.firmware}"
  output_dir = var.output_dir != "" ? var.output_dir : "${path.root}/../output"

  # The password lands in an XML file: escape the XML special characters.
  xml_password = replace(replace(replace(var.build_password, "&", "&amp;"), "<", "&lt;"), ">", "&gt;")

  autounattend = templatefile("${path.root}/autounattend.xml.pkrtpl", {
    uefi           = local.uefi
    image_name     = local.image_name
    admin_password = local.xml_password
    ui_language    = var.ui_language
    time_zone      = var.time_zone
  })

  serial_args = var.serial_log != "" ? [["-serial", "file:${var.serial_log}"]] : []

  # Packer keeps its own QMP connection open for the whole build, and a QMP
  # socket serves one client at a time. The CI screenshots therefore go
  # through a second, dedicated monitor.
  qmp_args = var.qmp_socket != "" ? [
    ["-chardev", "socket,id=oicshot,path=${var.qmp_socket},server=on,wait=off"],
    ["-mon", "chardev=oicshot,mode=control"],
  ] : []
}

source "qemu" "windows" {
  vm_name          = "${local.vm_name}.qcow2"
  output_directory = "${local.output_dir}/${local.vm_name}"

  iso_url      = var.iso_path
  iso_checksum = var.iso_checksum

  qemu_binary = var.qemu_binary
  accelerator = "kvm"
  cpu_model   = "host"
  cpus        = var.cpus
  memory      = var.memory
  headless    = var.headless

  # BIOS: i440fx, the Nova and Proxmox default. UEFI: q35 + OVMF without
  # Secure Boot. The boot file is also at \EFI\Boot\bootx64.efi (written by
  # Windows Setup), so the image needs no saved UEFI variables.
  machine_type      = local.uefi ? "q35" : "pc"
  efi_boot          = local.uefi
  efi_firmware_code = local.uefi ? var.ovmf_code : null
  efi_firmware_vars = local.uefi ? var.ovmf_vars : null
  efi_drop_efivars  = true

  disk_size          = var.disk_size
  disk_interface     = "virtio"
  format             = "qcow2"
  disk_discard       = "unmap"
  disk_detect_zeroes = "unmap"
  disk_compression   = true
  net_device         = "virtio-net"
  cdrom_interface    = "ide"

  # Second CD, assembled by scripts/build.sh: VirtIO drivers, updates,
  # QEMU guest agent, Cloudbase-Init and the oic\ scripts.
  cd_label = "OIC_SETUP"
  cd_files = ["${abspath(var.setup_dir)}/*"]
  cd_content = {
    "autounattend.xml" = local.autounattend
  }

  # Floppy with the VirtIO storage driver for Windows Setup: A: is the only
  # drive letter known in advance (see autounattend.xml.pkrtpl). QEMU adds
  # the floppy controller to q35 when a floppy is given.
  floppy_dirs = ["${abspath(var.setup_dir)}/drivers/viostor"]

  # UEFI Windows media ask to "Press any key to boot from CD or DVD".
  boot_wait    = local.uefi ? "2s" : "5s"
  boot_command = local.uefi ? ["<spacebar><wait1s><spacebar><wait1s><spacebar><wait1s><spacebar><wait1s><spacebar>"] : []

  qemuargs = concat(local.serial_args, local.qmp_args, [["-readconfig", "${path.root}/virtio-serial.cfg"]])

  # No connection to the guest: the build ends when the VM powers itself off
  # after sysprep. The October 2023 rollup takes most of the time.
  communicator     = "none"
  shutdown_timeout = var.shutdown_timeout
}

build {
  name    = "windows-server"
  sources = ["source.qemu.windows"]

  post-processor "checksum" {
    checksum_types = ["sha256"]
    output         = "${local.output_dir}/${local.vm_name}/${local.vm_name}.qcow2.{{.ChecksumType}}"
  }
}
