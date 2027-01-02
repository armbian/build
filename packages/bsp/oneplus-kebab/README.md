# OnePlus 8T UEFI images

Build the Debian Trixie image for the `current` branch.

```sh
./compile.sh build BOARD=oneplus-kebab BRANCH=current RELEASE=trixie BUILD_MINIMAL=yes BUILD_DESKTOP=no
```

The complete build publishes three images in `output/images`.

| Image | Destination |
| --- | --- |
| `<version>.u-boot.img` | Android `boot_a` or `boot_b`, or temporary boot through ABL |
| `<version>.efi.img` | EFI system partition mounted at `/boot/efi` |
| `<version>.rootfs.img` | Linux root partition mounted at `/` |

Check the Armbian SHA256 sidecars and decompress the images before use.
Verify the device's UFS layout and save a backup before writing partitions.
Confirm that each selected partition can hold the corresponding image.
The ESP defaults to 257 MiB FAT32 with 4096-byte sectors.
Set `UEFISIZE` and `EFI_FAT_SIZE` at build time if the device requires another size or FAT type.
GRUB finds the ext4 root filesystem by its UUID.

## Boot and recovery

The patches in `patch/u-boot/u-boot-qcom-uefi-phone` handle the ABL slot, SMBIOS and recovery reads.
The patches in `patch/u-boot/u-boot-oneplus-kebab` supply the device tree, EFI profile, recovery command and MAC addresses.

U-Boot automatically tries USB EFI and then the UFS EFI boot manager.
When both attempts return, it tries the recovery UKI from the ABL ramdisk in RAM, then from the current UFS boot slot.
If all attempts return, U-Boot stays at the serial console.
On ABL versions that accept temporary boot, load the image into RAM.

```sh
fastboot boot "<version>.u-boot.img"
```

For persistent boot, install the image to the intended Android boot slot.
The image uses Android boot header v2 and a separate ABL DTB with OnePlus DTBO matching properties.
It sets the recovery ramdisk load address to `0x02000000`, above the ABL DTB at `0x01f00000`.
On a OnePlus 8T with no ESP and no bootable USB drive, temporary ABL boot reached the RAM recovery and accepted SSH over USB NCM.
Recovery from the installed UFS boot slot still needs hardware validation.

Recovery stays in initramfs and leaves partitioning manual.
Connect over USB NCM. Run `ssh root@172.16.42.1` with password `1234`.
DHCP offers `172.16.42.2` to the USB host.
If the host already uses `172.16.42.1` for its own USB gadget, stop that gadget before connecting. On Armbian for Xiaomi Elish, run `sudo systemctl stop usbgadget-rndis.service` on the host.
Recovery includes tools to inspect partitions and create or check FAT and ext4 filesystems.

## Update the installed loader

`./compile.sh uboot BOARD=oneplus-kebab BRANCH=current` builds the U-Boot deb.
The complete image build installs `armbian-kebab-recovery-current` and saves the deb in `output/debs`.
The suffix identifies the kernel branch used to build recovery.
Each branch provides the virtual package `armbian-kebab-recovery` and installs `/usr/lib/armbian-kebab-recovery/recovery.efi`.
Install only one recovery branch at a time.

Use APT to switch branches or replace the old `armbian-kebab-recovery` package.
Pass the path to the desired branch deb to `sudo apt install`.
If the old package depends on U-Boot, upgrade U-Boot in the same APT transaction.
You can then switch U-Boot branches independently.

On a running OnePlus 8T UEFI system, preview the target partition.

```sh
sudo kebab-install-uboot --dry-run
```

Run `sudo kebab-install-uboot` to write and verify the current Android boot slot.
Without an image path, the installer reads `DIR` from `/usr/lib/u-boot/platform_install.sh`.
It bundles `u-boot-oneplus-kebab.img` with the installed recovery snapshot.
For older packages, it also checks the loader directory for `recovery.efi`.
Pass an explicit OnePlus 8T image path to install a bare loader or an existing recovery bundle.
Before writing, it checks the Android v2 header, payload checksum, section lengths and Kebab device tree. GRUB passes the current slot as `slot_suffix`, which the installer and `qbootctl` use.
