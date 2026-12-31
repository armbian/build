# Elish UEFI images

Use `BOARD=xiaomi-elish BRANCH=current` for the Elish image.
The board configuration installs Elish dependencies, firmware hooks and services.
The firmware hook includes firmware only.
The initramfs module list includes `msm` and the `novatek-nvt-spi` touch driver.
Initramfs-tools handles module inclusion and loading through `/etc/initramfs-tools/modules`.
The BSP keeps the original UCM, USB recovery and Bluetooth installation functions.
Both initramfs functions use inline heredocs and `add_file_from_stdin_to_bsp_destination`.
The generic `uefi-arm64-dt` image does not install the Elish BSP.
Full images require Debian trixie, forky or sid, or Ubuntu resolute.
The board uses distribution packages without the former noble PPA.
Install `hexagonrpcd`, not the PPA package `hexagonrpc`.
The BSP configures `hexagonrpcd.service` for `/dev/fastrpc-sdsp` and Elish firmware.
The image build enables this service.
`unudhcpd` still comes from the Armbian repository.
Verify its availability before adding another release.

Package references: [Debian trixie](https://packages.debian.org/trixie/hexagonrpcd),
[Ubuntu resolute](https://packages.ubuntu.com/resolute/otherosfs/hexagonrpcd).
These package checks do not replace hardware validation.

Build a complete image with `./compile.sh build` and the project's image options.
The `kernel` command only builds kernel packages.

The build publishes three images in `output/images`:

| File | Destination |
| --- | --- |
| `<version>.efi.img` | Existing EFI system partition, mounted at `/boot/efi` |
| `<version>.rootfs.img` | Existing Linux root partition, mounted at `/` |
| `<version>.u-boot.img` | `fastboot boot` or selected Android `boot_a` or `boot_b` partition |

The build uses a temporary GPT image to extract the EFI and rootfs images.
Flash the individual images into the existing UFS partitions to keep the device's GPT.
Confirm partition labels, sizes and backups on the device before flashing.
This repository does not assume partition numbers or repurpose Android userdata.
The EFI image uses 4096-byte FAT sectors. The root image uses 4096-byte ext4 blocks.
GRUB locates `/boot/grub` by filesystem UUID. Exporting preserves both filesystem UUIDs.

Elish defaults to a 257 MiB FAT32 ESP with 4096-byte sectors.
The exported EFI image must fit the device's ESP. Fastboot does not resize the FAT filesystem.
Read the device's partition size with `fastboot getvar partition-size:esp` before flashing.
Set `UEFISIZE=<MiB>` in the image build to select another size that fits the partition.
For example, a 285 MiB ESP accepts the default 257 MiB image or `UEFISIZE=285`.
A 256 MiB FAT32 image has too few clusters at this sector size. Do not truncate existing FAT images.
Flashing a smaller filesystem leaves unused space at the partition's end. The device's GPT remains unchanged.

The image build also builds and installs `linux-u-boot-xiaomi-elish-current`.
Build only the U-Boot package with:

```sh
./compile.sh uboot BOARD=xiaomi-elish BRANCH=current
```

Sources use the U-Boot `v2026.10` tag.
The patches in `patch/u-boot/u-boot-qcom-uefi-phone` handle the ABL slot, SMBIOS and recovery reads.
The patches in `patch/u-boot/u-boot-xiaomi-elish` supply the EFI profile, panel detection and recovery command.
The unified image uses the CSOT default DTB. ABL detection selects the actual panel.
Unknown panel identity falls back to CSOT. Verify both panels on hardware.

The deb appears in `output/debs`; it includes the image, configuration, build metadata and installer.
The installer reads `DIR` from `/usr/lib/u-boot/platform_install.sh` to locate `u-boot-xiaomi-elish.img`.
The image build exports U-Boot with a recovery UKI beside the EFI and rootfs images in `output/images`.
All three exports use the same version prefix and Armbian's compression and checksum settings.
Decompress `<version>.u-boot.img` before using it.
Run `fastboot boot` to start it temporarily, or flash it to the intended boot partition:

```sh
fastboot boot "<version>.u-boot.img"
# For persistent installation:
fastboot flash boot_a "<version>.u-boot.img"
# Or select boot_b instead.
```

The unified image supports both BOE and CSOT panels.
The GPT image contains no Android boot partition. Image construction does not flash U-Boot.
Staging `ELISH_UBOOT_DIST` or a separate firmware distribution is no longer required.

On the running Elish tablet, preview and install with:

```sh
sudo elish-install-uboot --dry-run
sudo elish-install-uboot
```

The installer reads exactly one `slot_suffix=_a` or `slot_suffix=_b` from `/proc/cmdline`.
It writes only the matching UFS `boot_a` or `boot_b` partition and verifies the written bytes.
It checks the Android boot header, payload checksum and Elish device tree before writing.
Pass an explicit Elish image path to install a bare loader or an existing recovery bundle.
Back up the selected boot partition before flashing.
Set `FORCE_UBOOT_UPDATE=yes` when building the BSP to enable flashing on U-Boot package upgrades.
The package reads the installed value from `/etc/armbian-release`. A failed flash fails package configuration.
On tablets with the default BSP, run `elish-install-uboot` directly.
Kernel upgrades do not invoke this installer.

U-Boot tries USB EFI and the EFI boot manager first in both boot modes.
If those attempts return, U-Boot starts the recovery UKI from the ABL ramdisk in RAM.
If the RAM payload is unavailable or fails, U-Boot tries the booted UFS slot.
The U-Boot menu also provides `Built-in Linux recovery`.
Stubble selects the BOE or CSOT Linux DTB using the panel identity from U-Boot.

Recovery stays in its initramfs. It never mounts rootfs or runs `switch_root` automatically.
Connect the tablet to a trusted host over USB. Run `ssh root@172.16.42.1` with password `1234`.
USB NCM DHCP assigns `172.16.42.2` to the host. Recovery SSH listens only on the USB gadget interface.
The recovery password is public and grants root access over USB while recovery runs.
Changing the rootfs password does not change the recovery password.
Custom images can also include keys from `/root/.ssh/authorized_keys` through `userpatches/customize-image.sh`.
Partitioning and formatting remain manual.
Recovery includes `parted`, `sfdisk`, `blkid`, `lsblk`, FAT/ext4 formatting and filesystem checks.
Use `lsblk -o NAME,SIZE,TYPE,PARTLABEL` to identify the existing UFS layout first.

The complete image build installs `armbian-elish-recovery-current` and saves the deb in `output/debs`.
The suffix identifies the kernel branch used to build recovery.
Each branch provides the virtual package `armbian-elish-recovery` and installs `/usr/lib/armbian-elish-recovery/recovery.efi`.
Install only one recovery branch at a time.

Use APT to switch branches or replace the old `armbian-elish-recovery` package.
Pass the path to the desired branch deb to `sudo apt install`.
If the old package depends on U-Boot, upgrade U-Boot in the same APT transaction.
You can then switch U-Boot branches independently.

Run `elish-install-uboot` without a path to bundle the installed loader and recovery payload.
This mode requires an installed recovery payload.
For older packages, the installer also checks the loader directory for `recovery.efi` or `recovery.itb`.
The standalone `uboot` build creates the loader only; recovery also needs the image's kernel and userspace.
Kernel upgrades leave the boot partition and recovery snapshot unchanged.
Rebuild the complete image to refresh the snapshot, then explicitly install the new firmware.
The bundled boot image has a 128 MiB build limit. The installer also checks the real partition capacity.
Validate fallback boot, USB networking and SSH on both panel variants before release.

Install a new UEFI rootfs. Migration from an existing ABL rootfs is unsupported.
The image build installs userspace dependencies before kernel packages.
Install the `uefi-arm64-dt` kernel, regenerate initramfs, then run `update-grub`.
Provide and mount an ESP before installing GRUB with `--removable --no-nvram`.
Flash the unified U-Boot image before first boot. BSP installation does not replace firmware.

GRUB reads the current slot from U-Boot SMBIOS type 128 on every boot.
It removes static `slot_suffix` arguments from the standard Linux menu configuration.
Custom menu entries must pass `$uboot_ab_cmdline` once.
The distribution's `qbootctl.service` runs `qbootctl -m`.
It reads `slot_suffix` to mark the booted slot successful.
Missing or malformed arguments follow [qbootctl's native behavior](https://github.com/linux-msm/qbootctl/blob/0.2.2/bootctrl_impl.c).

Keep kernels and initramfs files in the root filesystem's `/boot`.
Each Stubble kernel embeds matching BOE and CSOT device trees.
Rebuild the kernel package after changing either device tree.
Do not add a GRUB `devicetree` command.
Keep versioned kernel and initramfs pairs for rollback.

The display quirks apply only to Elish. The PLL quirk also requires bonded C-PHY.
The DSI0 trigger derives from Dmitry Baryshkov's synchronization change.
The PLL sequence derives from Neil Armstrong's `93c97bc8d85d` fix.
The development test-pattern patch is removed.
Verify display operation after its removal and check other devices before release.

Hardware acceptance still requires both panels, dynamic slot handoff, audio, touch, Wi-Fi, Bluetooth and charging.
Perform two kernel upgrades and one rollback with unchanged Android boot partition hashes.
Record the device's memory size, panel identity, firmware hash and running DTB for each test.
