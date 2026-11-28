### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=Gale 6.6 Kernel (BakaSU + SUSFS + BORE)
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=gale
device.name2=gust
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
split_boot;

if [ -f "$SPLITIMG/ramdisk.cpio" ]; then
  unpack_ramdisk;
  # If migrating from an LKM-patched boot image, restore original init and drop LKM files
  if [ -f "$RAMDISK/init.real" ]; then
    ui_print "- Removing legacy LKM KernelSU from ramdisk...";
    mv -f "$RAMDISK/init.real" "$RAMDISK/init";
    chmod 750 "$RAMDISK/init";
  fi;
  rm -f "$RAMDISK/kernelsu.ko" "$RAMDISK/ksu_block_modules" "$RAMDISK/ksu_config";
  write_boot;
else
  flash_boot;
fi;
## end boot install
