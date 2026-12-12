# U-Boot patches for the Rockchip v5 lineage (Seeed rework line)

Target: `rockchip-linux/u-boot` @ `v5`. Used by `BRANCH=vendor-next`
(`BOOTPATCHDIR=u-boot-seeed/rockchip-v5`).

Clean-base workflow: build the v5 EVB support green, then layer recomputer
board deltas (dts, defconfig, usbplug) as reviewable increments.

- `defconfig/*_defconfig`: verbatim v5 EVB copies. rk3576 builds green;
  rk3588 hangs (empty RSA_N/E/C_SIZE in syncconfig, binman wants u-boot.itb)
- `dt/`, `dt_uboot/`: empty; board files land in phase 2
- `0001-mac-from-eeprom.patch`: board EEPROM MAC ahead of the native
  vendor_storage/cpuid fallbacks
- usbplug defconfigs: per-board `<board>-usbplug_defconfig` (SFC/SPI-NOR
  Maskrom recovery folded in); the industrial/module variants point the
  DTB at their own dts (eMMC RockUSB; sfc0 disabled on board)

Precheck for new boards: `make <defconfig> && grep -E "^CONFIG_.*=$" .config`
— empty hex/int symbols hang syncconfig (SYS_LOAD_ADDR, RSA sizes).

Bring-up: `./compile.sh uboot BOARD=... BRANCH=vendor-next`
