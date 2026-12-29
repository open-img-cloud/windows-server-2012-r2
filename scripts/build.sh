#!/usr/bin/env bash
# Builds a Windows Server 2012 R2 x64 cloud image (qcow2, BIOS or UEFI) for
# OpenStack or Proxmox from YOUR Windows Server 2012 R2 DVD, on Linux with
# QEMU/KVM and Packer.
#
# Usage:
#   scripts/build.sh --iso PATH --deps DIR [--edition EDITION]
#                    [--firmware bios|uefi] [--headless false]
#                    [--prepare-only] [-- extra packer args]
#
#   DIR: the packages listed in deps.sha256 (updates, virtio-win ISO,
#        Cloudbase-Init MSI), under their original file names. Each one is
#        checked against deps.sha256 before use.
#   EDITION: standard (default), datacenter, or *-core
#   --prepare-only: assemble the setup CD and validate, no build (no KVM needed)
#
# Output: output/windows-server-2012-r2-<edition>-<firmware>/*.qcow2
set -euo pipefail

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }

iso="" deps="" edition="standard" firmware="bios" headless="true" prepare_only="false"
extra=()
while [ $# -gt 0 ]; do
  case "$1" in
    --iso) iso="$2"; shift 2 ;;
    --deps) deps="$2"; shift 2 ;;
    --edition) edition="$2"; shift 2 ;;
    --firmware) firmware="$2"; shift 2 ;;
    --headless) headless="$2"; shift 2 ;;
    --prepare-only) prepare_only="true"; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; extra=("$@"); break ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$firmware" in bios|uefi) ;; *) echo "--firmware must be bios or uefi" >&2; exit 2 ;; esac
if [ -z "$iso" ] || [ -z "$deps" ]; then
  echo "--iso and --deps are required" >&2
  usage >&2
  exit 2
fi
[ -f "$iso" ] || { echo "ISO not found: $iso" >&2; exit 1; }
[ -d "$deps" ] || { echo "deps directory not found: $deps" >&2; exit 1; }

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

qemu_binary="$(command -v qemu-system-x86_64 || true)"
if [ -z "$qemu_binary" ] && [ -x /usr/libexec/qemu-kvm ]; then
  qemu_binary=/usr/libexec/qemu-kvm
fi
missing=()
if [ "$prepare_only" = "false" ]; then
  [ -n "$qemu_binary" ] || missing+=(qemu-system-x86_64)
  command -v qemu-img >/dev/null || missing+=(qemu-img)
fi
for bin in packer xorriso sha256sum; do
  command -v "$bin" >/dev/null || missing+=("$bin")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "missing tools: ${missing[*]} (see README, Prerequisites)" >&2
  exit 1
fi
if [ "$prepare_only" = "false" ] && [ ! -w /dev/kvm ]; then
  echo "/dev/kvm is not writable: enable KVM and add your user to the kvm group" >&2
  exit 1
fi

# OVMF (UEFI only), without Secure Boot.
ovmf_args=()
if [ "$firmware" = "uefi" ]; then
  code="" vars=""
  for pair in \
    "/usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd" \
    "/usr/share/OVMF/OVMF_CODE.fd:/usr/share/OVMF/OVMF_VARS.fd" \
    "/usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd" \
    "/usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd" \
    "/usr/share/qemu/ovmf-x86_64-code.bin:/usr/share/qemu/ovmf-x86_64-vars.bin"; do
    if [ -f "${pair%%:*}" ] && [ -f "${pair##*:}" ]; then
      code="${pair%%:*}" vars="${pair##*:}"
      break
    fi
  done
  if [ -n "$code" ]; then
    ovmf_args=(-var "ovmf_code=$code" -var "ovmf_vars=$vars")
  elif [ "$prepare_only" = "false" ]; then
    echo "OVMF firmware not found (package ovmf or edk2-ovmf)" >&2
    exit 1
  fi
fi

# Every package must match deps.sha256 (lines "<sha256>  <vault key>").
echo "Checking the packages in $deps against deps.sha256"
while read -r sum key; do
  [ -n "$sum" ] || continue
  f="$deps/${key##*/}"
  [ -f "$f" ] || { echo "missing package: ${key##*/}" >&2; exit 1; }
  echo "$sum  $f" | sha256sum -c --quiet - || { echo "sha256 mismatch: ${key##*/}" >&2; exit 1; }
done < "$repo_root/deps.sha256"

pick() { # first file of $deps matching a glob
  local f
  for f in "$deps"/$1; do [ -f "$f" ] && { echo "$f"; return; }; done
  echo "no package matching $1 in $deps" >&2
  exit 1
}

# OIC_SETUP CD contents.
setup="$repo_root/build/setup"
rm -rf "$setup"
mkdir -p "$setup/updates" "$setup/msi" "$setup/drivers"
for kb in kb5030329 kb5031419; do
  cp "$(pick "windows8.1-$kb-x64*.msu")" "$setup/updates/$kb.msu"
done
cp "$(pick 'CloudbaseInitSetup_0_9_11_x64.msi')" "$setup/msi/"

# VirtIO: the Windows Server 2012 R2 (2k12R2) drivers. pvpanic and viorng
# are optional, the others are not.
virtio="$(pick 'virtio-win-*.iso')"
for drv in viostor vioscsi NetKVM Balloon vioserial viorng pvpanic; do
  if ! xorriso -osirrox on -indev "$virtio" -extract "/$drv/2k12R2/amd64" "$setup/drivers/$drv" 2>/dev/null; then
    case "$drv" in
      viorng|pvpanic) echo "note: no 2k12R2 $drv driver in $virtio"; rm -rf "${setup:?}/drivers/$drv"; continue ;;
      *) echo "no 2k12R2 $drv driver in $virtio" >&2; exit 1 ;;
    esac
  fi
  # xorriso keeps the read-only modes of the ISO: make the copy writable.
  chmod -R u+w "$setup/drivers/$drv"
  rm -f "$setup/drivers/$drv"/*.pdb
done
# QEMU guest agent 100.0.0, the agent proven on the Windows Server 2008 and
# 2008 R2 images.
cp "$(pick 'qemu-ga-x64-100.0.0.0-3.el7ev.msi')" "$setup/msi/qemu-ga-x86_64.msi"
chmod -R u+w "$setup"
[ -f "$setup/drivers/viostor/viostor.inf" ] || { echo "no 2k12R2 viostor driver in $virtio" >&2; exit 1; }

# Red Hat signing certificates of the drivers: trusted in the guest before
# pnputil runs, otherwise Windows asks whether to trust the publisher and
# the setup task, which has no console, waits forever (or, with no UI, the
# package is refused). Every distinct certificate is kept; a catalog
# without one (signed by Microsoft only) needs none.
mkdir -p "$setup/oic"
n=0
declare -A seen=()
for cat in "$setup"/drivers/*/*.cat; do
  pem=$(openssl pkcs7 -inform DER -in "$cat" -print_certs |
    awk '/^subject=.*Red Hat/{p=1} p{print} p&&/END CERTIFICATE/{exit}')
  [ -n "$pem" ] || { echo "note: no Red Hat certificate in ${cat#"$setup"/}"; continue; }
  # Recent community ISOs (0.1.221 for one) carry 2k12 and 2k12R2 drivers
  # signed with a self-signed certificate: x64 Windows does not load them.
  if [ "$(printf '%s\n' "$pem" | openssl x509 -noout -subject_hash)" = "$(printf '%s\n' "$pem" | openssl x509 -noout -issuer_hash)" ]; then
    echo "${cat#"$setup"/} has a self-signed certificate, Windows will not load the driver: use virtio-win 0.1.189" >&2
    exit 1
  fi
  fp=$(printf '%s\n' "$pem" | openssl x509 -noout -fingerprint -sha256)
  [ -n "${seen[$fp]:-}" ] && continue
  seen[$fp]=1
  n=$((n + 1))
  printf '%s\n' "$pem" | openssl x509 > "$setup/oic/redhat-$n.cer"
done
echo "Red Hat certificates: $n"

# In-guest scripts; cmd.exe wants CRLF line endings.
cp -R "$repo_root/setup/oic/." "$setup/oic/"
for f in "$setup"/oic/*.cmd "$setup"/oic/*.conf "$setup"/oic/*.xml; do sed -i 's/\r\{0,1\}$/\r/' "$f"; done

# Build only Administrator password: random, never stored in the repository.
# It is replaced at first boot by Cloudbase-Init (SetUserPasswordPlugin).
if [ -z "${PKR_VAR_build_password:-}" ]; then
  PKR_VAR_build_password="Oic-$(head -c 18 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 20)-9a"
  export PKR_VAR_build_password
fi

iso_sum="$(sha256sum "$iso" | cut -d' ' -f1)"
cd "$repo_root/packer"
# The plugin index at releases.hashicorp.com fails now and then; packer then
# falls back to GitHub, which has no recent release of the plugin (404).
for try in 1 2 3 4 5; do
  packer init . && break
  [ "$try" -lt 5 ] || { echo "packer init failed 5 times" >&2; exit 1; }
  sleep $((try * 10))
done
packer validate -var "iso_path=$iso" -var "setup_dir=$setup" -var "edition=$edition" \
  -var "firmware=$firmware" "${ovmf_args[@]}" .
if [ "$prepare_only" = "true" ]; then
  echo "Setup CD ready in $setup (--prepare-only: no build)"
  exit 0
fi
PACKER_LOG="${PACKER_LOG:-0}" packer build \
  -var "iso_path=$iso" \
  -var "iso_checksum=sha256:$iso_sum" \
  -var "setup_dir=$setup" \
  -var "edition=$edition" \
  -var "firmware=$firmware" \
  -var "headless=$headless" \
  -var "qemu_binary=$qemu_binary" \
  "${ovmf_args[@]}" "${extra[@]}" .

out="$repo_root/output/windows-server-2012-r2-$edition-$firmware"
echo
echo "Image ready: $out/windows-server-2012-r2-$edition-$firmware.qcow2"
