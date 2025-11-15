# PXE Booting RPi CM4 lite with Debian preseed

This is to document the way I was able to get the Uptime Labs Compute blades ("rpiblades") using the Raspberry Pi CM4 lite to not only PXE boot, but to more easily install current versions of Debian.  The overall intent of this was to be able to treat my rpiblades as close to my other systems within my home lab in regards to deployment, configuration, and eventual redeployment.

## Overview

tl;dr: PXE provisioning anything onto the NVMe storage of a RPi CM4 lite on Uptime Labs Compute Blades 

I received my first set of rpiblades back in May 2025 and I didn't realize how much I didn't know about Raspberry Pis and specifically the differences with their boards and their Compute Modules.  I've spent the better part of the last few months trying to figure out a way to easily provision them using my existing lab infrastructure.  There is Uptime Labs's Orchestrator, tinkerbell provisioning, and a plethera of other methods but all of them would require me to make significant changes to my lab environment; which I was not willing to do.  During my initial look into the CM4, I found there was a was to provide it a UEFI bootloader; which means I should be able to use my existing infrastructure.  And that is were this journey began. I will spare you the insane ideas and methods to get my originally desired OSs to work, so this is how I am currently provisioning my blades with Debian 12 using my existing PXE infrastructure.

## Repo Contents

#### README.md

General readme file

#### bcm2711-rpi-cm4.dtb

Upon finalizing my scripts I realized the checksum of my DTB was not what was normally provided by the pftf/RPi4 team.  I have been unable to relocate how I acquired this file, but none of the DTB file from the pftf/RPi4 versions, Uptime Labs UEFI firmware, nor Debian version matched.  I did attempt to manually modify the original DTBs from pftf/RPi4 v1.42 but didn't use them.

#### efi_location_fix.sh

Even though my preseed selects the NVMe as the boot device, I found the installer was adding the EFI directory to my SD card.  This script will check the MMC device for the EFI directory and move it to the NVMe device. 

#### efi_updater.sh

This script allows for modification of the boot options and order of the RPI_EFI.fd file.  I found using efibootmgr was not able to work like a normal system, but was able to use `virt-fw-vars` from the **python3-virt-firmware** package was able to.  efi_updater.sh is a wrapper script that mount the MMC block device, look for the RPI_EFI.fd file, and then make modifications based on the parameter given as run time.  More will be explain on option later.


## Existing Lab Setup and Additional Items

- The Foreman - upstream of Red Hat's Satellite, and my provisioner within my lab.
  - [Link](https://theforeman.org/)
  - DHCP
  - TFTP
  - PXE templates (things specific to this will be explained within the documentation of this repo)
  - HTTP/S - for getting the EFI fix scripts; other protocols can be used, but not documented here

- USBboot - updating EEPROM and boot order
  - [GitHub Link](https://github.com/raspberrypi/usbboot)

- pftf/RPi4 - provides the UEFI firmware for the CM4
  - [GitHub Link](https://github.com/pftf/RPi4)

- My Debian 12 laptop - for preparing the SD cards, and updating the EEPROM/boot order

**Note**: The Foreman can be replaced with less complicated services; I've used Satellite/The Foreman for years and am fairly comfortable with it.


## Workflow

### Overview

- Update EEPROM on CM4 lite 
- Prepare SD card with pftf/RPi4
- Update preseed files
- Positioning of EFI fix scripts

To annotate my own work, I will include my steps in each subsection; however, it is suggested for anyone using this repo to read the appropriate documentation for each tool.

### Update EEPROM on CM4 lite

References:
  - [Raspberry Pi bootloader Configuration](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#raspberry-pi-bootloader-configuration)
  - [USBboot](https://github.com/raspberrypi/usbboot)

**Note**: 
  - One note of difference between the instructions on the references and the blade is the nRPIBOOT button instead of using the jumper 
  - I also used the newest firmware at the time from the `rpi-eeprom/firmware-2711/stable` directory as the base bin file.

1. Follow the steps in the links above to setup your workstation to run USBboot up until building the EEPROM image
2. Under the `recovery` directory, modify the bootorder in `boot.conf` try the SD card first, then NVMe or other option you want to try
```
BOOT_ORDER=0xf61
```
3. Build the image


### Prepare SD card with pftf/RPi4

References:
  - [pftf/RPi4](https://github.com/pftf/RPi4)

I found the Uptime Lab fork of the pftf/RPi4 was not able to PXE boot in my environment.

**Note**: Debian prefers the `System Table Selection` to be `DeviceTree`; but `ACPI + Devicetree` also works. This can be done on first boot or manually with virt-fw-vars by setting the `SystemTableMode` to either `0x00000002` or `0x00000001`, respectively.

1. Create a new partition on the SD card, labeling it as an EFI and format the partition as FAT of vFAT
2. Mount the partition
3. If desired, modify the `config.txt`.  The following increases the CPU to 2 GHz, and limit the GPU to 64M
```
[cm4]
over_voltage=6
arm_freq=2000
gpu_mem=64
```
4. Copy the entire pftf/RPi directory to the SD card
5. Replace the `bcm2711-rpi-cm4.dtb` file with the one in this repo
6. Remove the SD card and put it into the SD card slot on the rpiblade


### Update preseed files

I will include the changes I had to make to my Foreman server near the end; however, for the preseed to get the EFI options write, I had to make a few adjustments.

Things added:
- install wget, python3-virt-firmware 
- add to my late_command to pull the scripts and run them

```
d-i pkgsel/include string cloud-init wget python3-virt-firmware'
```

```
d-i preseed/late_command string \
   /usr/bin/wget --no-check-certificate https://<%= foreman_server_fqdn %>/pub/rpiblade_scripts/efi_location_fix.sh -O /target/root/efi_location_fix.sh && \
      in-target chmod +x /root/efi_location_fix.sh; \
      /target/root/efi_location_fix.sh; \
   /usr/bin/wget --no-check-certificate https://<%= foreman_server_fqdn %>/pub/rpiblade_scripts/efi_updater.sh      -O /target/root/efi_updater.sh      &&  \
      in-target chmod +x /root/efi_updater.sh;  \
      in-target sh -c '/root/efi_updater.sh system-rebuild 2>&1 | /usr/bin/tee /root/efi_updater.output'; 
```

The efi_updater.sh script needs to be run with `in-target` so it will run within the installed OS environment.  The primary reason it so the script will have access to all the things it will need.

### Positioning of EFI fix scripts

As shown in the last subsection, place the 2 scripts in a place the preseed can get them.  Obviously, if not using a web server, wget might not be necessary.


## Licensing

GPL-3 

The DTB files within this repo are licensed under the terms described in the
[Raspberry Pi boot files README](https://github.com/raspberrypi/firmware/blob/master/README.md).

For all tools and softwares mentioned within this repo, all rights reserved for the original owners.  I make no claim of ownership or otherwise to any of the software, 
tools, or other items mentioned within this document not covered in this License section.