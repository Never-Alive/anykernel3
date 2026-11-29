### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=Zorix-kernel
kernel.revision=6.12
kernel.compiler=Neutron Clang 24.0.0
kernel.made=Lucifer
anykernel3.made=osm0sis @ xda-developers
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=haydn
device.name2=haydnin
device.name3=haydnpro
supported.versions=15-17
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties


### AnyKernel install
# boot shell variables
BLOCK=boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_BLOCK_DISPLAY=1;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot;

# Install /init wrapper (logsaver). Required to boot 6.12 on the 5.4-based ROM:
# it shims props (adb, ro.bpf.kver_override), usb rc and triggers boot_wlan.
if [ -f "$BIN/logsaver" ] && [ -f "$RAMDISK/init" ]; then
  ui_print " " "Installing /init wrapper...";
  [ -f "$RAMDISK/init.android" ] || mv "$RAMDISK/init" "$RAMDISK/init.android";
  cp -f "$BIN/logsaver" "$RAMDISK/init";
  set_perm 0 0 750 "$RAMDISK/init" "$RAMDISK/init.android";
fi;

write_boot;
## end boot install


# vendor_boot shell variables
BLOCK=vendor_boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_BLOCK_DISPLAY=1;
NO_MAGISK_CHECK=1;

# reset for vendor_boot patching
reset_ak;

# vendor_boot install
dump_boot;

# Replace vendor_boot ramdisk modules with 6.12 modules
if [ -d "$AKHOME/vendor_modules" ] && [ "$(ls -A "$AKHOME/vendor_modules" 2>/dev/null)" ]; then
  ui_print " " "Installing 6.12 vendor_boot modules...";
  rm -rf "$RAMDISK/lib/modules";
  mkdir -p "$RAMDISK/lib/modules";
  set_perm 0 0 755 "$RAMDISK/lib";
  cp -af "$AKHOME/vendor_modules/." "$RAMDISK/lib/modules/";
  set_perm_recursive 0 0 755 644 "$RAMDISK/lib/modules";
fi;

# Ensure required 6.12 cmdline parameters are set without breaking recovery boot
patch_cmdline "androidboot.force_normal_boot=" "";
patch_cmdline "pcie_ports=" "pcie_ports=compat";
patch_cmdline "clk_ignore_unused" "clk_ignore_unused";
patch_cmdline "pd_ignore_unused" "pd_ignore_unused";
patch_cmdline "fw_devlink=" "fw_devlink=permissive";

write_boot;
## end vendor_boot install
