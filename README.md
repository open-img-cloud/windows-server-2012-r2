# Windows Server 2012 R2: build your own cloud image

<p>
  <a href="https://github.com/open-img-cloud/windows-server-2012-r2/actions/workflows/lint.yml"><img alt="Lint" src="https://github.com/open-img-cloud/windows-server-2012-r2/actions/workflows/lint.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-GPL--2.0-blue"></a>
</p>

> **Build your own: no published image.** This repository holds the tooling
> to build a Windows Server 2012 R2 x64 cloud image for **OpenStack** or
> **Proxmox VE** from **your own** Windows Server 2012 R2 DVD, on a Linux host
> with KVM. openimages.cloud does not distribute Windows images.

> **Security warning.** Windows Server 2012 R2 reached the end of its extended
> support on October 10, 2023. The image built here carries the last public
> monthly rollup, nothing after it (later fixes are paid Extended Security
> Updates). Use it only for legacy workloads, isolated from the Internet.

## What you get

One compressed, sysprepped `qcow2` per build:

- Windows Server 2012 R2 x64, Standard or Datacenter (Server with a GUI or
  Server Core);
- **BIOS** (i440fx) or **UEFI** (q35 and OVMF, without Secure Boot);
- patched to **October 2023**: servicing stack (KB5030329), then the October
  2023 monthly rollup (KB5031419); superseded components removed;
- Remote Desktop over TLS 1.2, with a key and a SHA-256 certificate made by
  each instance at first boot;
- VirtIO drivers for 2012 R2 (storage virtio-blk and virtio-scsi, network,
  balloon, serial, and RNG and pvpanic when the ISO has them) and the QEMU
  guest agent (without VSS);
- Cloudbase-Init 0.9.11: hostname, Administrator password, SSH keys and
  user data from the metadata service or the config drive, C: extended to
  the disk size. It runs with `OPENSSL_ia32cap=~0x0`: its OpenSSL 1.0.2d
  crashes in the SHA-1 code for the CPU SHA extensions;
- Remote Desktop and ping allowed, no hibernation, high performance power
  plan.

## Licensing and activation

Licensing is the operator's job; the kit does not change it.

- The CI builds from the Windows Server 2012 R2 **evaluation** DVD, which
  installs without a product key: Windows runs as an evaluation (180 days),
  for testing only. The evaluation terms do not grant a right to
  redistribute it ([Microsoft license terms][ms-useterms]). Do not publish
  images built from it.
- A retail or volume licensing DVD asks for a key: add a `ProductKey`
  element to `UserData` in `packer/autounattend.xml.pkrtpl` (a public KMS
  client setup key, [GVLK][gvlk], installs it unactivated).
- With your own licence: enter your product key after the first boot
  (`slmgr -ipk <key>`, then `slmgr -ato`), or point the instance to your KMS
  server.

## How the build works

As for the Windows Server 2008 R2 kit, Packer does not connect to the VM
(`communicator = "none"`). Everything runs inside the guest, from a second
CD (`OIC_SETUP`) assembled by `scripts/build.sh`:

1. Windows Setup with `autounattend.xml` (VirtIO storage driver from a
   floppy).
2. First logon: `setup\oic\start.cmd` registers `setup\oic\setup.cmd` as a
   startup task running as SYSTEM.
3. `setup.cmd` runs one stage per boot: VirtIO drivers, KB5030329,
   KB5031419, component store cleanup, then the network driver, the
   QEMU guest agent and Cloudbase-Init; it applies the image settings,
   cleans up and runs `sysprep /generalize /oobe /shutdown`.
4. Packer waits for the VM to power off and compresses the disk.

Progress goes to the first serial port (`-var serial_log=...`), one line per
step; the last line is `OIC-SETUP-DONE`, or `OIC-SETUP-FAILED` followed by a
power off. No network access is needed during the build.

## Prerequisites

Linux x86_64 with KVM (`/dev/kvm` writable), `qemu-system-x86_64`,
`qemu-img`, `xorriso`, `openssl`, `sha256sum`, OVMF for UEFI builds,
[Packer][packer] 1.10 or later, 4 GiB of RAM and 50 GB of disk.

## Inputs

- **The DVD**: Windows Server 2012 R2 x64 **with Update** (KB2919355 integrated)
  (evaluation DVD:
  `9600.17050.WINBLUE_REFRESH.140317-1640_X64FRE_SERVER_EVAL_EN-US-IR3_SSS_X64FREE_EN-US_DV9.ISO`,
  sha256 in `iso.sha256`). The edition is picked by
  its name in `install.wim` (`-var image_name=...` for another one):

  | Image name | Edition | `--edition` |
  |---|---|---|
  | Windows Server 2012 R2 SERVERSTANDARD | Standard | `standard` |
  | Windows Server 2012 R2 SERVERDATACENTER | Datacenter | `datacenter` |
  | Windows Server 2012 R2 SERVERSTANDARDCORE | Standard (Server Core) | `standard-core` |
  | Windows Server 2012 R2 SERVERDATACENTERCORE | Datacenter (Server Core) | `datacenter-core` |

- **The packages** listed in `deps.sha256`, in one directory, under their
  original names. `scripts/build.sh` checks each one against its sha256.

  | Package | Source |
  |---|---|
  | `windows8.1-kb5030329-x64_*.msu`, `windows8.1-kb5031419-x64_*.msu` | [Microsoft Update Catalog][catalog] (the SHA-1 is part of each file name) |
  | `virtio-win-0.1.189.iso` | [virtio-win archive][virtio]: its `2k12R2` drivers are used. Do not take a recent ISO: in 0.1.221 these drivers have a self-signed certificate, and x64 Windows does not load them. Those of 0.1.189 (August 2020) were signed before the Microsoft cross certificate expired (February 2021) |
  | `qemu-ga-x64-100.0.0.0-3.el7ev.msi` | [QEMU guest agent archive][qga] (`qemu-ga-x64.msi` of 100.0.0, renamed), as on the Windows Server 2008 and 2008 R2 images. The MSI is not signed, the pinned sha256 is the check |
  | `CloudbaseInitSetup_0_9_11_x64.msi` | [Cloudbase-Init 0.9.11][cbi], as on the Windows Server 2008 and 2008 R2 images |

- **A root certificate**, `setup/oic/verisign-universal-root.cer`: VeriSign
  Universal Root Certification Authority (SHA-1
  `3679ca35668772304d30a5fb873b0fa77bb70d54`), for the signatures and the
  timestamps of the VirtIO drivers on a guest without Internet access. Its
  public key is the one of the Microsoft cross certificate in the driver
  catalogs.

## Build

```sh
git clone https://github.com/open-img-cloud/windows-server-2012-r2.git
cd windows-server-2012-r2

# Standard, BIOS
scripts/build.sh --iso ~/iso/ws2012r2.iso --deps ~/iso/deps-ws2012r2

# Datacenter, UEFI, with the in-guest log in serial.log
scripts/build.sh --iso ~/iso/ws2012r2.iso --deps ~/iso/deps-ws2012r2 \
  --edition datacenter --firmware uefi -- -var serial_log=$PWD/serial.log

# Assemble the setup CD and validate only (no KVM needed)
scripts/build.sh --iso ~/iso/ws2012r2.iso --deps ~/iso/deps-ws2012r2 --prepare-only
```

Boot test of the result: guest agent, hostname and password through an
OpenStack metadata server (`scripts/metadata-server.py`, reached by an
iptables redirect, so sudo is needed), the posted password decrypted with
the instance key and checked by a logon in the guest, C: extended to a
60 GB disk, Remote Desktop over TLS:

```sh
scripts/smoke.sh output/windows-server-2012-r2-standard-bios/windows-server-2012-r2-standard-bios.qcow2 bios
```

## Upload to OpenStack Glance

```sh
openstack image create "Windows Server 2012 R2 Standard" --private \
  --disk-format qcow2 --container-format bare \
  --file output/windows-server-2012-r2-standard-bios/windows-server-2012-r2-standard-bios.qcow2 \
  --property os_type=windows --property os_distro=windows --property os_version=2012r2 \
  --property hw_firmware_type=bios --property hw_disk_bus=virtio \
  --property hw_qemu_guest_agent=yes --property hw_vif_model=virtio \
  --min-disk 40 --min-ram 2048
```

UEFI image: `hw_firmware_type=uefi` and `hw_machine_type=q35`.

The flavor disk must be at least 40 GB. Get the Administrator password with
`nova get-password <server> <private key>` (the key pair must be RSA), or
pass one with the `admin_pass` metadata. Without a metadata API, the first
boot waits about a minute and a half before it reads the config drive.

## Import into Proxmox VE

```sh
qm create 9012 --name ws2012r2-template --memory 4096 --cores 2 --ostype win8 \
  --scsihw virtio-scsi-single --net0 virtio,bridge=vmbr0 --agent enabled=1
qm set 9012 --virtio0 local-lvm:0,import-from=/path/windows-server-2012-r2-standard-bios.qcow2
qm set 9012 --ide2 local-lvm:cloudinit --boot order=virtio0
qm set 9012 --citype configdrive2 --ciuser Administrator --cipassword '<password>'
qm template 9012
```

UEFI image: add `--machine q35 --bios ovmf --efidisk0
local-lvm:1,efitype=4m,pre-enrolled-keys=0` before `qm template`.

## Known limits

- **Network configuration**: Cloudbase-Init 0.9.11 does not apply static
  network settings from the metadata on Windows; the image relies on DHCP
  (the OpenStack and Proxmox default).
- **No Secure Boot**: the UEFI image is built and tested without it.
- **No VSS freeze**: the guest agent is installed without its VSS provider;
  snapshots of a running instance are crash consistent only.
- **No WinRM listener and no activation from Cloudbase-Init**: those plugins
  are left out; Remote Desktop is the remote access, and activation is done
  by the operator (`slmgr /skms <host>` then `slmgr /ato`).
- **Updates**: only the servicing stack and the monthly rollup are
  installed; .NET Framework updates and fixes never included in a monthly
  rollup are not.

## Validation and CI

`.github/workflows/lint.yml` runs on every pull request: `packer fmt`,
`packer validate` for every edition and firmware, rendering of `autounattend.xml`
checked by `xmllint`, `xmllint` on the sysprep answer file, Cloudbase-Init
configuration syntax, `bash -n` and `shellcheck`, Python syntax, the format
of the pinned files, and a check that no em dash slipped in.

`.github/workflows/build.yml` is a manual build on a GitHub-hosted runner
with KVM. It fetches the DVD and the packages pinned in `iso.sha256` and
`deps.sha256` from the project's private ISO vault, builds, checks the
in-guest log, boots the image once (`scripts/smoke.sh`), and stores the
image in another private bucket, `windows-server-2012-r2`. The image is never a workflow artifact, and
never published.

`.github/workflows/openstack-test.yml` is a manual test of a stored image
on a real OpenStack (Infomaniak Public Cloud, `scripts/ci/openstack-test.sh`):
private Glance image with the properties above, hostname from the Nova
metadata server, password readable with `nova get-password`, and an RDP
logon with it (a wrong one is refused). Everything it creates is deleted at
the end, and the password is masked in the logs.

## Repository layout

```
packer/
  windows.pkr.hcl            source and build (communicator none)
  variables.pkr.hcl          inputs, documented
  autounattend.xml.pkrtpl    Windows Setup answer file (BIOS and UEFI)
  virtio-serial.cfg          guest agent channel of the build VM (-readconfig)
setup/oic/
  rdp-certificate.cmd        Remote Desktop certificate of each instance
  start.cmd                  first logon: registers the setup task
  setup.cmd                  in-guest build, one stage per boot
  Unattend.xml               sysprep answer file
  cloudbase-init*.conf       Cloudbase-Init 0.9.11 configuration
  *-root.cer                 roots of the driver signatures (see Inputs)
scripts/
  build.sh                   Linux entry point (assembles the setup CD)
  smoke.sh                   boot test of a built image (guest agent)
  ci/                        CI helpers (vault, screenshots, OpenStack test)
iso.sha256, deps.sha256      pinned inputs (sha256 and path in the vault)
```

## License

GPL-2.0 for the tooling in this repository. Windows, the updates, the
VirtIO drivers and Cloudbase-Init keep their own licenses.

[gvlk]: https://learn.microsoft.com/windows-server/get-started/kms-client-activation-keys
[ms-useterms]: https://www.microsoft.com/en-us/useterms
[catalog]: https://www.catalog.update.microsoft.com/
[virtio]: https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-virtio/
[qga]: https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-qemu-ga/qemu-ga-win-100.0.0.0-3.el7ev/
[cbi]: https://github.com/cloudbase/cloudbase-init/releases/tag/0.9.11
[packer]: https://developer.hashicorp.com/packer
