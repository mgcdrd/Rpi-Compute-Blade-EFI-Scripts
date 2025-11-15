#!/bin/sh
#====================================================================================
#====================================================================================
# pftf/RPi4 EFI updater
#
#   Developer:  mgcdrd
#
#   Purpose:  Used to create, delete, or otherwise modify the boot options and 
#               bootorder of the RPI_EFI.fd during runtime. Intended so updates
#               don't require to be made during boot time. Developer built to fix
#               kickstart rebuilds not setting bootorder correctly.
#
#   Use:  efi_updater.sh [fix | remove-all | force-create | os-first | pxe-first | bootorder-fix]
#           fix           - will remove any Boot entry that has the 'BOOT_OPTION_NAME' string, recreate 1
#           remove-all    - will remove all Boot entries that have the 'BOOT_OPTION_NAME' string
#           force-create  - will create a new entry using the 'BOOT_OPTION_NAME' and NVME storage
#           os-first      - sets the 'BOOT_OPTION_NAME' as first boot option; creates Boot entry if one does not exist
#           pxe-first     - sets the 'UEFI PXE IPv4' option as first boot
#           bootorder-fix - replaces the BootOrder with list in RESTORE_BOOTORDER (UEFI PXEv4 first)
#
#        Note:  if no parameter is given, assumes it's in a script and will:
#                 1. delete all Boot00XX with BOOT_OPTION_NAME as name
#                 2. create a Boot00XX with BOOT_OPTION_NAME as name
#                 3. set the Boot00XX as first boot order
#   
#   History:
#     - 09/08/25 - creation
#     - 11/03/25 - transferformed to sh (dash) for debian preseed
#====================================================================================
#====================================================================================
set -x

# Setting for now since only have Debian working
export BOOT_OPTION_NAME="debian"
export EFI_BOOT_FILE="grubaa64"

#Expert variables, do not touch unless you know what you are doing
export BOOT_MODE_ENABLED="01000000"
export BOOT_MODE_HIDDEN="00000000"
export EFI_BACKUP_YES=
export TEMP_MNT_DIR=/tmp/temp
export JSON_DIR=/target/root/efi-json

export VIRT_FW_VARS=$(find /usr/bin /target -name virt-fw-vars 2> /dev/null)
export ICONV=$(find /usr/bin /target -name iconv 2> /dev/null)
export OD=$(find /usr/bin /target -name od 2> /dev/null)


# Cheater strings until i figure out how to find them myself
export BOOT_OPTION_LENGTH="8c00" # this needs to calculated at some time and reversed
export ACPI_STRING="02010c00d041080a00000000"
export PCI_STRING="010106000000"
export DATA_STRING="010106000000"
export DRIVE_PRE_STRING="0317100001000000"
export PARTITION_PRE_STRING="04012a0001000000"
export UUID_POST_STRING="020204043600"
export BOOT_OPTION_CLOSE="00007fff0400"

#======================================================
#
# Functions - 
#
#======================================================

# Used to get little endian of string 
#get_little_endian () {

#}

#calculate_length () {

#}

#======================================================
#
# Functions - Interact with with the RPI_EFI.fd file
#
#======================================================

#===================
# Mount NVMe or MMC, if NVMe doesn't have RPI_EFI.fd
#===================
mount_efi(){
  echo "INFO: Attempting to mount EFI at ${TEMP_MNT_DIR}"

  mkdir ${TEMP_MNT_DIR}

  #EFI_NVME=$(blkid | grep -E "nvme.*(EFI|msdos)" | awk -F: '{print $1}')
  EFI_MMC=$(blkid | grep -E "mmc.*(EFI|msdos)" | awk -F: '{print $1}')

  # using this to check if NVMe can be used, or MMC
  for path in ${EFI_NVME} ${EFI_MMC}; do
    echo "--INFO: Checking is $path has RPI_EFI.fd file"
    mount $path ${TEMP_MNT_DIR}
    if find  ${TEMP_MNT_DIR} -name "RPI_EFI.fd" | grep -q .; then
      echo "--INFO: EFI files found on $path; moving on using it"
      return
    fi
  done

  echo "--ERROR: Not EFI files found, exiting script...check ${TEMP_MNT_DIR}"
  exit 1
}

#===================
# Make a backup of the RPI_EFI.fd file, only once per run 
#===================
make_backup() {
  echo "INFO: Checking for recent backup"
  if [ -z "$EFI_BACKUP_YES" ]; then
    echo "--INFO: Making backup"
    cp ${TEMP_MNT_DIR}/RPI_EFI.fd  ${TEMP_MNT_DIR}/RPI_EFI.fd.$(date +"%Y%m%d_%H%M%S")
    EFI_BACKUP_YES="done"
    echo "  --INFO: finished backup, returning to calling function"
    return
  fi
  echo "--INFO: No backup necessary, returning..."
}

#===================
# Write to the RPI_EFI.fd file given a file to write with (can't delete, but can add/modify)
#===================
write_to_fd() {
  echo "INFO: Writing to RPI_EFI.fd"
  make_backup
  $VIRT_FW_VARS \
    --inplace ${TEMP_MNT_DIR}/RPI_EFI.fd \
    --set-json /${JSON_DIR}/$1 2> /dev/null && \
  echo "--INFO: Write successful, returning..."
}

#===================
# Delete entry from RPI_EFI.fd
#===================
delete_from_fs() {
  echo "INFO: Delete $1 from RPI_EFI.fd"
  make_backup
  $VIRT_FW_VARS \
    --inplace ${TEMP_MNT_DIR}/RPI_EFI.fd \
    --delete $1 2> /dev/null && \
  echo "--INFO: Delete successful, returning..."
}

#======================================================
#
# Functions - 
#
#======================================================

#=====================
# takes comma separated list for boot options, transcodes it and sets the BootOption
#=====================
set_bootoption(){

  echo "INFO: Setting BootOrder"
  echo "--INFO:  Reversing boot orders received: $@"
  BOOTORDER_REVERSED=
  for piece in "$@"; do
    len=${#piece}
    while [ $len -gt 0 ]; do
      pair=$(echo "$piece" | cut -c $(($len - 1))-$len )
      BOOTORDER_REVERSED="${BOOTORDER_REVERSED}${pair}"
      len=$((len - 2))
    done
  done
  echo "--INFO: Boot order in little Endian: $BOOTORDER_REVERSED"

  # write it all
  echo "--INFO: Creating BootOrder JSON"
  cat > ${JSON_DIR}/bootorder.json <<EOF
  {
    "variables": [
      {
        "name": "BootOrder",
        "guid": "8be4df61-93ca-11d2-aa0d-00e098032b8c",
        "attr": 7,
        "data": "${BOOTORDER_REVERSED}"
      }
    ]
  }
EOF
  write_to_fd bootorder.json
}


#===================
# create a $BOOT_OPTION_NAME Boot Option
## BOOT_MODE_ENABLED---BOOT_OPTION_LENGTH---boot option name---0000---ACPI_STRING---PCI_STRING---DATA_STRING---DRIVE_PRE_STRING---by_path---PARTITION_PRE_STRING---start_hex_rev---diff_hex_rev---part_uuid---closing
#===================
create_os_boot() {

  echo "INFO: Creating OS Boot Option"

  # So we can set the right Boot number, get the number of existing
  CURRENT_BOOTS=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep -c "^Boot00")
  CURRENT_BOOTS_PADDED=$(printf "%04s" "${CURRENT_BOOTS}" | tr ' ' '0')
## BOOT_OPTION_LENGTH---boot option name---0000---ACPI_STRING---PCI_STRING---DATA_STRING---DRIVE_PRE_STRING---by_path---PARTITION_PRE_STRING---start_hex_rev---diff_hex_rev---part_uuid---closing
  # Start building the string with all the info
  OS_DATA_STRING="${BOOT_MODE_ENABLED}"

  # until i figure out how to calcuate the length of the description, hardcoded
  if [ "$BOOT_OPTION_NAME" = "debian" ]; then
    OS_DATA_STRING="${OS_DATA_STRING}${BOOT_OPTION_LENGTH}"
  fi

  # convert the BOOT_OPTION_NAME to HEX little endian and add it to the data string
  OS_NAME_HEX_BIG=$(echo -n "${BOOT_OPTION_NAME}" | $ICONV -f UTF-8 -t UTF-16LE | $OD -An -v -t x1 | tr -d ' \n')
  OS_DATA_STRING="${OS_DATA_STRING}${OS_NAME_HEX_BIG}"

  # add padding
  OS_DATA_STRING="${OS_DATA_STRING}0000"
  # Cheater strings until i have more mental energy - add ACPI, and root ACPI hardware info
  OS_DATA_STRING="${OS_DATA_STRING}${ACPI_STRING}${PCI_STRING}${DATA_STRING}"

  # now add the disk information
  DISK_INFO=$(find /dev/disk/by-id -name "nvme-eui*" | grep -o "[0-9a-f]\{16\}" | uniq)
  OS_DATA_STRING="${OS_DATA_STRING}${DRIVE_PRE_STRING}${DISK_INFO}"

  # add partition start and size
  read START END <<EOF
    $(fdisk -l /dev/nvme0n1 | awk '$1 == "/dev/nvme0n1p1" {print $2, $3}')
EOF
  DIFF=$((END - START + 1))
  
  START_IN_HEX=$(printf "%016x\n" $START)
  START_HEX_REV=""
  for i in $(seq 0 2 14); do
    byte=$(echo "$START_IN_HEX" | cut -c$((i+1))-$((i+2)))
    START_HEX_REV="${byte}${START_HEX_REV}"
  done

  DIFF_IN_HEX=$(printf "%016x\n" $DIFF)
  DIFF_HEX_REV=""
  for i in $(seq 0 2 14); do
    byte=$(echo "$DIFF_IN_HEX" | cut -c$((i+1))-$((i+2)))
    DIFF_HEX_REV="${byte}${DIFF_HEX_REV}"
  done

  OS_DATA_STRING="${OS_DATA_STRING}${PARTITION_PRE_STRING}${START_HEX_REV}${DIFF_HEX_REV}"

  #get the PARTUUID 
  OS_UUID=$(blkid | grep -E "nvme.*(EFI|msdos)" | sed -nE 's/.*PARTUUID="([0-9a-f-]{36})"/\1/p' | sed 's/-/ /g')
  #reverse the first sets of fields
  UUID_REVERSED=
  for piece in $(echo ${OS_UUID} | cut -c-18 ); do
    i=$(echo "$piece" | wc -c)
    i=$((i - 1))  # subtract 1 because wc -c counts newline

    while [ "$i" -gt 0 ]; do
      # extract two chars starting at position i-2
      start=$((i - 2))
      if [ "$start" -lt 0 ]; then
        start=0
      fi
      # Use POSIX 'cut' to extract substring
      chunk=$(printf "%s" "$piece" | cut -c $((start + 1))-$i )
      UUID_REVERSED="${UUID_REVERSED}${chunk}"
      i=$((i - 2))
    done
  done
  UUID_REVERSED="${UUID_REVERSED}$(echo $OS_UUID |cut -c19- | sed 's/ //g')"

  OS_DATA_STRING="${OS_DATA_STRING}${UUID_REVERSED}${UUID_POST_STRING}"

  # convert the EFI PATH
  OS_EFI_PATH="\EFI\\$(echo $BOOT_OPTION_NAME | tr '[:upper:]' '[:lower:]')\\${EFI_BOOT_FILE}.efi"
  OS_EFI_PATH_ENCODED=$(echo -n "$OS_EFI_PATH" | $ICONV -f UTF-8 -t UTF-16LE | $OD -An -v -t x1 | tr -d ' \n')
  OS_DATA_STRING="${OS_DATA_STRING}${OS_EFI_PATH_ENCODED}${BOOT_OPTION_CLOSE}"

  mkdir -p ${JSON_DIR}
  cat > ${JSON_DIR}/Boot${CURRENT_BOOTS_PADDED}.json <<EOF
{
  "variables": [
    {
      "name": "Boot${CURRENT_BOOTS_PADDED}",
      "guid": "8be4df61-93ca-11d2-aa0d-00e098032b8c",
      "attr": 7,
      "data": "${OS_DATA_STRING}"
    }
  ]
}
EOF

  # Write to the boot file
  write_to_fd Boot${CURRENT_BOOTS_PADDED}.json
}

#===================
# remove any $BOOT_OPTION_NAME in the Boot Options
#===================
delete_os_boot() {

  echo "INFO: Deleting OS Boot Options"

  echo "--INFO: Looking for any ${BOOT_OPTION_NAME} boot options"
  EXISTING_OS_BOOTS=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "${BOOT_OPTION_NAME}" | grep -o "Boot[0-9]\{4\}")
  
  # if none were found, return, can skip the rest
  if [ -z "$EXISTING_OS_BOOTS" ]; then
    echo "--INFO: No existing ${BOOT_OPTION_NAME} found, returning..."
    return
  fi

  echo "--INFO: existing ${BOOT_OPTION_NAME} found:  $(echo ${EXISTING_OS_BOOTS} | sed 's/Boot//')"
  echo "--INFO: Removing them now..."

  # Go ahead and get the BootOrder from RPI_EFI.fd to edit it as well
  ORIG_BOOTORDER=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "^BootOrder" | sed -e "s/^BootOrder.*order:[ ]\{0,\}//" -e "s/,//g")
  echo "--INFO: Pre-edit BootOrder: ${ORIG_BOOTORDER}"
  
  # Make a copy that will be edited for later comparision
  NEW_BOOTORDER="${ORIG_BOOTORDER}"
  
  # make the changes...
  for option in ${EXISTING_OS_BOOTS}; do
    delete_from_fs "$option"
    NEW_BOOTORDER=$(echo $NEW_BOOTORDER | sed -e "s/$(echo ${option} | cut -c5- )//" -e "s/^ ,//" -e "s/, $//")
  done

  
  set_bootoption ${NEW_BOOTORDER}
  
  echo "--INFO: original boot order: ${ORIG_BOOTORDER}"
  echo "--INFO: current boot order: $($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep '^BootOrder')"

  # reset to nothing...everything is global scoped in bash....
  EXISTING_OS_BOOTS=
  ORIG_BOOTORDER=
  NEW_BOOTORDER=

}

#===================
# removes OS boots from BootOptions and make a new one with 
#   BOOT_OPTION_NAME first
#===================
set_os_first() {

  echo "INFO: Setting ${BOOT_OPTION_NAME} as first boot"

  echo "--INFO: Locating any existing ${BOOT_OPTION_NAME}"
  EXISTING_OS_BOOTS=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "${BOOT_OPTION_NAME}" | grep -o "Boot[0-9]\{4\}" | sed -e "s/Boot//g" -e "s/$/ /")
  
  # Using while to find BOOT_OPTION_NAME or create on, and then check again
  while [ -z "$EXISTING_OS_BOOTS" ]; do
    EXISTING_OS_BOOTS=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep ${BOOT_OPTION_NAME} | grep -o "Boot[0-9]\{4\}" | sed -e "s/Boot//g" -e "s/$/ /")
    if [ -z "$EXISTING_OS_BOOTS" ]; then
      echo "--INFO: Unable to find a ${BOOT_OPTION_NAME} boot entry, making one"
      create_os_boot
    fi 
  done

  # now to find Boot Order for BOOT_OPTION_NAME 
  ORIG_BOOTORDER=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "^BootOrder" | sed -e "s/^BootOrder.*order:[ ]\{0,\}//" -e "s/,//g")
  NEW_BOOTORDER="${ORIG_BOOTORDER}"

  #check if BOOT_OPTION_NAME option is first
  if [ "$NEW_BOOTORDER" = *"$EXISTING_OS_BOOTS"* ]; then
    echo "--INFO:  $BOOT_OPTION_NAME is first, returning..."
    return
  fi

  # removing any existing boot options for BOOT_OPTION_NAME
  echo "--INFO: $BOOT_OPTION_NAME is not first, fixing"
  for option in ${EXISTING_OS_BOOTS}; do
    NEW_BOOTORDER=$(echo $NEW_BOOTORDER | sed "s/option//g")
  done
  NEW_BOOTORDER="${EXISTING_OS_BOOTS}${NEW_BOOTORDER}"

  #now setting the new boot option
  echo "--INFO: original boot order: ${ORIG_BOOTORDER}"
  echo "--INFO: current boot order: ${NEW_BOOTORDER}"
  set_bootoption ${NEW_BOOTORDER}
}

#===================
# finds the IPv4 PXE boot and sets it first
#===================
set_pxe_first() {
  echo "INFO: Setting IPv$ PXE boot first"

  PXE_BOOT_OPTION=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "UEFI PXEv4" | grep -o "Boot[0-9]\{4\}" | sed -e "s/Boot//g")

  ORIG_BOOTORDER=$($VIRT_FW_VARS --input ${TEMP_MNT_DIR}/RPI_EFI.fd --print 2>/dev/null | grep "^BootOrder" | sed -e "s/^BootOrder.*order:[ ]\{0,\}//" -e "s/,//g")
  NEW_BOOTORDER=$(echo ${ORIG_BOOTORDER} | sed "s/$PXE_BOOT_OPTION//")
  NEW_BOOTORDER="${PXE_BOOT_OPTION}${NEW_BOOTORDER}"

  #now setting the new boot option
  echo "--INFO: original boot order: ${ORIG_BOOTORDER}"
  echo "--INFO: current boot order: ${NEW_BOOTORDER}"
  set_bootoption ${NEW_BOOTORDER}
}


#=====================
# help output
#=====================
help(){
  echo
  echo "$(basename $0)  [recreate-os | remove-os | force-create | os-first | pxe-first | bootorder-fix | clean-bootorder]"
  echo "    remove-os       - will remove all Boot entries that have the 'BOOT_OPTION_NAME' string"
  echo "    os-first        - sets the 'BOOT_OPTION_NAME' as first boot option; creates Boot entry if one does not exist"
  echo "    pxe-first       - sets the 'UEFI PXE IPv4' option as first boot"
#  echo "    bootorder-fix   - replaces the BootOrder with list in RESTORE_BOOTORDER (UEFI PXEv4 first)"
  echo "    system-rebuild  - use to remove any 'BOOT_OPTION_NAME', recreate one, and set it to first"
  echo
}


#======================================================
#
# Main script 
#
#======================================================

mkdir -p ${JSON_DIR} ${TEMP_MNT_DIR}

#mount_efi
case $1 in 
  os-first)
    mount_efi
    set_os_first
    ;;
  pxe-first)
    mount_efi
    set_pxe_first
    ;;
  remove-os)
    mount_efi
    delete_os_boot
    ;;
  system-rebuild)
    mount_efi
    delete_os_boot
    set_os_first
    ;;
  "")
    help
    ;;
  *)
    echo "ERROR: '$1' does not exist, returning...."
    ;;
esac
umount ${TEMP_MNT_DIR}
rm -rf ${TEMP_MNT_DIR}
