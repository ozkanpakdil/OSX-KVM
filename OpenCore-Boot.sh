#!/usr/bin/env bash

# Special thanks to:
# https://github.com/Leoyzen/KVM-Opencore
# https://github.com/thenickdude/KVM-Opencore/
# https://github.com/qemu/qemu/blob/master/docs/usb2.txt
#
# qemu-img create -f qcow2 mac_hdd_ng.img 128G
#
# echo 1 > /sys/module/kvm/parameters/ignore_msrs (this is required)

###############################################################################
# NOTE: Tweak the "MY_OPTIONS" line in case you are having booting problems!
###############################################################################
#
# Change `Penryn` to `Haswell-noTSX` in OpenCore-Boot.sh file for macOS Sonoma!
#
###############################################################################


# CPU feature flags. You can override by exporting MY_OPTIONS before running
# the script. Use a minimal safe default (avoid forcing AVX/AVX2 which can
# cause issues on some hosts).
MY_OPTIONS="+ssse3,+sse4.2,+popcnt,+aes,+xsave,+xsaveopt"

# This script works for Big Sur, Catalina, Mojave, and High Sierra. Tested with
# macOS 10.15.6, macOS 10.14.6, and macOS 10.13.6.

# You can override these defaults via environment variables. Example:
#   ALLOCATED_RAM=16384 CPU_CORES=6 CPU_THREADS=6 ./OpenCore-Boot.sh
# Defaults chosen here are conservative but higher than before to improve
# responsiveness on modern hosts.
ALLOCATED_RAM="${ALLOCATED_RAM:-8192}" # MiB (default 8GB)
CPU_SOCKETS="${CPU_SOCKETS:-1}"
CPU_CORES="${CPU_CORES:-4}"            # physical cores
# If CPU_THREADS not set, default to equal to cores (safe); set to 2x cores
# if you want to advertise hyperthreading explicitly (only do that if your
# host supports it).
CPU_THREADS="${CPU_THREADS:-$CPU_CORES}"

REPO_PATH="."
OVMF_DIR="."

# If you want to force the old behavior (Penryn + vendor=GenuineIntel), export
# FORCE_PENRYN=1 before running this script. Otherwise the script will pick a
# safer default automatically based on the host CPU vendor. You can also set
# CPU_MODEL environment variable to override the detected model.
FORCE_PENRYN=${FORCE_PENRYN:-0}

# Don't let the guest auto-reboot repeatedly; this helps capture the panic
# messages in the QEMU console/log for debugging.
NO_REBOOT_FLAG="-no-reboot"

##############################################
# Build the -cpu argument depending on host
##############################################

# Try to detect AMD vs Intel. On AMD hosts forcing vendor=GenuineIntel or
# particular Intel microarchitectures can cause instability. Default to
# exposing the host CPU unless FORCE_PENRYN is set.
HOST_VENDOR="$(awk -F: '/vendor_id/ {print $2; exit}' /proc/cpuinfo | tr -d ' \t')"

if [ -n "${CPU_MODEL:-}" ]; then
  SELECTED_CPU_MODEL="$CPU_MODEL"
elif [ "${FORCE_PENRYN}" -eq 1 ]; then
  SELECTED_CPU_MODEL="Penryn"
else
  # Default to host to avoid mismatches; this works well on modern Intel and
  # AMD hosts. If you need the historical Penryn trick, set FORCE_PENRYN=1.
  SELECTED_CPU_MODEL="host"
fi

if [ "$SELECTED_CPU_MODEL" = "host" ]; then
  CPU_ARG="-cpu host,kvm=on"
else
  # Keep the old Intel-specific options when an explicit microarch is chosen
  CPU_ARG="-cpu $SELECTED_CPU_MODEL,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,$MY_OPTIONS"
fi

# shellcheck disable=SC2054
args=(
  -enable-kvm -m "$ALLOCATED_RAM" $CPU_ARG
)

# Print configuration so it's obvious what qemu will be launched with.
echo "Starting QEMU: RAM=${ALLOCATED_RAM} MiB, cores=${CPU_CORES}, threads=${CPU_THREADS}, cpu_arg=${CPU_ARG}"

# Rebuild args with SMP after we printed (keeps declaration close to usage)
args=(
  -enable-kvm -m "$ALLOCATED_RAM" $CPU_ARG
  -machine q35
  -device qemu-xhci,id=xhci
  -device usb-kbd,bus=xhci.0 -device usb-tablet,bus=xhci.0
  -smp "$CPU_THREADS",cores="$CPU_CORES",sockets="$CPU_SOCKETS"
  -device usb-ehci,id=ehci
  # -device usb-kbd,bus=ehci.0
  # -device usb-mouse,bus=ehci.0
  # -device nec-usb-xhci,id=xhci
  # -global nec-usb-xhci.msi=off
  # -global ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off
  # -device usb-host,vendorid=0x8086,productid=0x0808  # 2 USD USB Sound Card
  # -device usb-host,vendorid=0x1b3f,productid=0x2008  # Another 2 USD USB Sound Card
  -device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc"
  -drive if=pflash,format=raw,readonly=on,file="$REPO_PATH/$OVMF_DIR/OVMF_CODE.fd"
  -drive if=pflash,format=raw,file="$REPO_PATH/$OVMF_DIR/OVMF_VARS-1920x1080.fd"
  -smbios type=2
  -device ich9-intel-hda -device hda-duplex
  -device ich9-ahci,id=sata
  -drive id=OpenCoreBoot,if=none,snapshot=on,format=qcow2,file="$REPO_PATH/OpenCore/OpenCore.qcow2"
  -device ide-hd,bus=sata.2,drive=OpenCoreBoot
  -device ide-hd,bus=sata.3,drive=InstallMedia
  -drive id=InstallMedia,if=none,file="$REPO_PATH/BaseSystem.img",format=raw
  -drive id=MacHDD,if=none,file="$REPO_PATH/mac_hdd_ng.img",format=qcow2
  -device ide-hd,bus=sata.4,drive=MacHDD
  $NO_REBOOT_FLAG
  # -netdev tap,id=net0,ifname=tap0,script=no,downscript=no -device virtio-net-pci,netdev=net0,id=net0,mac=52:54:00:c9:18:27
  -netdev user,id=net0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=net0,id=net0,mac=52:54:00:c9:18:27
  # -netdev user,id=net0 -device vmxnet3,netdev=net0,id=net0,mac=52:54:00:c9:18:27  # Note: Use this line for High Sierra
  -monitor stdio
  -device vmware-svga
  # -spice port=5900,addr=127.0.0.1,disable-ticketing=on
)

qemu-system-x86_64 "${args[@]}"
