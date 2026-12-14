### AnyKernel3 Ramdisk Mod Script
## POCO F7 / Redmi Turbo 4 Pro (onyx, SM8735) — HOS4 GKI 6.6

### AnyKernel setup
properties() { '
kernel.string=Luminaire-personal — POCO F7 (onyx) HOS4 GKI 6.6
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=onyx
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
BLOCK=boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_MAGISK_CHECK=1;

# import functions/variables and setup patching
. tools/ak3-core.sh

kernel_version=$(uname -r)

ui_print " "
ui_print " Luminaire-personal — POCO F7 (onyx) HOS4 GKI 6.6"
ui_print " Running : $kernel_version"
ui_print " "

# Guard: ensure the current ROM is on a 6.6.* GKI kernel base
case "$kernel_version" in
  6.6.*) ;;
  *)
    abort "Aborting: this package is for 6.6.* GKI kernels (found: $kernel_version)"
    ;;
esac

ui_print " Flashing kernel Image into boot partition..."

if [ -L "/dev/block/bootdevice/by-name/init_boot_a" ] || [ -L "/dev/block/by-name/init_boot_a" ]; then
    split_boot
    flash_boot
else
    dump_boot
    write_boot
fi

ui_print " "
ui_print " Done! Reboot to load the new kernel."
ui_print " "
## end boot install
