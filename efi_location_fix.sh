#!/bin/sh
#====================================================================================
#====================================================================================
# Debian RPi EFI location fix
#
#   Developer:  mgcdrd
#
#   Purpose:  Checks if the grub efi file is on the NVMe storage.  During my testing, preseed
#               would put the efi files on the mmcblk drive, which is a problem.
#            
#
#   Use: efi_location_fix.sh  
#
#
#   History:
#     - 10/02/25 - creation
#====================================================================================
#====================================================================================

OS="debian"
EFI_FILE="grubaa64.efi"
NOT_ON_DISK="mmcblk0"
ON_DISK="nvme0n1"


# Find the dev paths for the given *ON_DISK so we can compare them
NOT_DISK_DEV=$(blkid | grep -E "${NOT_ON_DISK}.*(EFI|vfat)" | awk -F: '{print $1}')
ON_DISK_DEV=$(blkid | grep -E "${ON_DISK}.*(EFI|vfat)" | awk -F: '{print $1}')


# find the mount point, if any
NOT_DISK_MNT=$(mount | grep "${NOT_DISK_DEV:-"abcdefgh"}" | awk '$3 ~ /^\// { print $3}')
ON_DISK_MNT=$(mount | grep "${ON_DISK_DEV:-"abcdefgh"}" | awk '$3 ~ /^\// { print $3}')


# if the right disk is mounted, and the EFI_FILE exists on it, just quit
if [ -n ${ON_DISK_MNT} ] && [ -f ${ON_DISK_MNT}/EFI/${OS}/${EFI_FILE} ]; then
  echo "All is good, exiting successfully"
  exit 0
fi

# if the wrong disk is mounted, and the EFI_FILE is there, fix it
if [ -n ${NOT_DISK_MNT} ] && [ -f ${NOT_DISK_MNT}/EFI/${OS}/${EFI_FILE} ]; then
  TEMP_DIR=${ON_DISK_MNT}
  if [ -z ${ON_DISK_MNT} ]; then
    mkdir /tmp/correction
    mount ${ON_DISK_DEV} /tmp/correction
    TEMP_DIR=/tmp/correction
  fi

  cp -pr ${NOT_DISK_MNT}/EFI ${TEMP_DIR}
  # fix fstab
  NOT_DISK_UUID=$(blkid -s UUID -o value ${NOT_DISK_DEV})
  ON_DISK_UUID=$(blkid -s UUID -o value ${ON_DISK_DEV})
  sed -i "/\/boot\/efi/s/${NOT_DISK_UUID}/${ON_DISK_UUID}/" /target/etc/fstab

  echo "fixed wrong location"
  exit 0
fi

echo "condition unknown, exiting failed"
exit 1
