# Rockchip RK3539 quad core 2GB LPDDR3 16GB eMMC 100M Ethernet USB2 HDMI CVBS IR SWT6621S
declare -g BOARD_NAME="R35"
declare -g BOARD_VENDOR="mekotronics"
declare -g BOARDFAMILY="rk35xx"
declare -g BOARD_MAINTAINER=""
declare -g INTRODUCED="2026"
declare -g KERNEL_TARGET="vendor"
declare -g BOOT_FDT_FILE="rockchip/rk3539-mekotronics-r35.dtb"
declare -g IMAGE_PARTITION_TABLE="msdos"
declare -g SERIALCON="ttyS0:1500000" # uart0; the board DT drops the vendor fiq-debugger (no ttyFIQ0)

# Mainline U-Boot v2027.01 + Kwiboo's RK3538/RK3539 support (patch/u-boot/v2027.01/board_mekotronics-r35), board DT
# in dt_uboot/, defconfig in defconfig/. BL31-only (no OP-TEE); DDR blob as ROCKCHIP_TPL. MaskROM: the button behind the
# audio jack (SARADC ch1 download key) held at power-on; RAMBOOT with EXT=rkusbboot (usb471/usb472 images).
declare -g BOOTCONFIG="mekotronics-r35-rk3539_defconfig"
declare -g BOOT_SCENARIO="binman"
declare -g DDR_BLOB="rk35/rk3538_ddr_1184MHz_v1.03.bin" # works, faster than vendor blobs
declare -g BL31_BLOB="rk35/rk3538_bl31_v1.04.elf" # works
declare -g ROCKUSB_BLOB="rk35/rk3538_spl_loader_v1.03.102.bin" # untested
declare -g SRC_EXTLINUX="yes"
declare -g SRC_CMDLINE="earlycon=uart8250,mmio32,0xfdc50000 console=tty1 console=ttyS0,1500000"
enable_extension "uboot-mainline-mmc-env-storage" # store u-boot env in mmc (boot0/boot1)

#### rk3538 and other newer socs have new boot stages and merging requirements.
#### use the vendor stuff to do the required gymnastics.
#### this is done in the board file in the hopes that we'll soon have binman et al do what's needed and this can die.
#### if you find yourself copy/pasting this, STOP, and refactor into rockchip64_common (BOOT_SOC et al)
function post_family_config__mekotronics_r35_use_mainline_uboot_with_boot_merger_gynastics() {
	display_alert "$BOARD" "mainline u-boot overrides for $BOARD / $BRANCH" "info"
	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2027.01-rc5"
	declare -g BOOTPATCHDIR="v2027.01"
	declare -g BOOTDIR="u-boot-${BOARD}"

	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin u-boot-rockchip-idblock.bin u-boot-rockchip-loader.bin u-boot-rockchip-usb471.bin u-boot-rockchip-usb472.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	# RK3538/RK3539 BootROM wants Rockchip's dboot before the DDR blob over USB (usb471), and rboot before it in the
	# idblock on SD/eMMC: https://github.com/Kwiboo/scripts/blob/main/u-boot/RK3538MINIALL-ramboot.ini
	declare -g RKUSBBOOT_LOADER_BLOB="u-boot-rockchip-loader.bin" # for EXT=rkusbboot: RKNS header + dboot + DDR, then usb472

	# boot_merger (x86, via qemu if needed): u-boot-rockchip-loader.bin (for 'rkdeveloptool db') and
	# u-boot-rockchip-idblock.bin (rboot + DDR + SPL), written over the idbloader part of u-boot-rockchip.bin
	function uboot_custom_postprocess() {
		display_alert "${BOARD}" "boot_merger: rboot/dboot loader and idblock" "info"
		cat <<- RK3538_RAMBOOT_INI > rk3538-ramboot.ini
			[CHIP_NAME]
			NAME=RK351B
			[VERSION]
			MAJOR=1
			MINOR=0
			[CODE471_OPTION]
			NUM=2
			Path1=${RKBIN_DIR}/rk35/rk3538_dboot_v1.00.bin
			Path2=u-boot-rockchip-usb471.bin
			Sleep=1
			[CODE472_OPTION]
			NUM=1
			Path1=u-boot-rockchip-usb472.bin
			[LOADER_OPTION]
			NUM=3
			LOADER1=FlashBL12
			LOADER2=FlashData
			LOADER3=FlashBoot
			FlashBL12=${RKBIN_DIR}/rk35/rk3538_rboot_v1.00.bin
			FlashData=u-boot-rockchip-usb471.bin
			FlashBoot=spl/u-boot-spl.bin
			[DOWNLOADBOOT1_PARAM]
			LOAD_ADDR=0xfafe4000
			FLAG=0x0
			[LOADER1_PARAM]
			LOAD_ADDR=0xfafe4000
			FLAG=0x0
			[LOADER2_PARAM]
			LOAD_ADDR=0xfafd1000
			FLAG=0x0
			[OUTPUT]
			PATH=u-boot-rockchip-loader.bin
			IDB_PATH=u-boot-rockchip-idblock.bin
			[SYSTEM]
			NEWIDB=true
			[FLAG]
			CREATE_IDB=true
			471_RC4_OFF=true
			RC4_OFF=true
		RK3538_RAMBOOT_INI
		run_host_x86_binary_logged "${RKBIN_DIR}/tools/boot_merger" rk3538-ramboot.ini
		rm -f rk3538-ramboot.ini
		[[ -f u-boot-rockchip-loader.bin && -f u-boot-rockchip-idblock.bin ]] || exit_with_error "boot_merger did not produce the RK3538 loader/idblock"
	}

	# u-boot-rockchip.bin (idbloader + FIT) at 32 KiB, then the rboot idblock over its idbloader part
	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
		dd "if=$1/u-boot-rockchip-idblock.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}
}

# Boot order: SD, then USB, then eMMC (default: mmc1 mmc0 nvme scsi usb pxe dhcp spi; no NVMe/SCSI here)
function pre_config_uboot_target__mekotronics_r35_boot_order() {
	declare -a r35_uboot_targets=("mmc1" "usb" "mmc0" "pxe" "dhcp")
	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: boot order '${r35_uboot_targets[*]}'" "info"
	sed -i -e "s/#define BOOT_TARGETS.*/#define BOOT_TARGETS \"${r35_uboot_targets[*]}\"/" include/configs/rockchip-common.h
	regular_git diff -u include/configs/rockchip-common.h || true
}

function post_config_uboot_target__extra_configs_for_mekotronics_r35() {
	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable EFI debugging commands" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_EFIDEBUG
	run_host_command_logged scripts/config --enable CONFIG_CMD_NVEDIT_EFI

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable more filesystems support" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_BTRFS

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable more compression support" "info"
	run_host_command_logged scripts/config --enable CONFIG_LZO
	run_host_command_logged scripts/config --enable CONFIG_BZIP2
	run_host_command_logged scripts/config --enable CONFIG_ZSTD

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable networking cmds" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_NFS
	run_host_command_logged scripts/config --enable CONFIG_CMD_WGET
	run_host_command_logged scripts/config --enable CONFIG_CMD_DNS
	run_host_command_logged scripts/config --enable CONFIG_PROT_TCP
	run_host_command_logged scripts/config --enable CONFIG_PROT_TCP_SACK

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable LWIP (new networking stack)" "info"
	run_host_command_logged scripts/config --enable CONFIG_NET_LWIP

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable MBed TLS stuff" "info"
	run_host_command_logged scripts/config --enable CONFIG_WGET_HTTPS
	run_host_command_logged scripts/config --enable CONFIG_WGET_CACERT
	run_host_command_logged scripts/config --enable CONFIG_MBEDTLS_LIB

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable ACM gadget" "info"
	run_host_command_logged scripts/config --enable CONFIG_USB_FUNCTION_ACM

	return 0
}

# U-Boot's extlinux passes the initrd raw (addr:size), so the mkimage-wrapped uInitrd won't do: use the plain
# initrd, through a /boot/initrd.img symlink that an initramfs hook keeps current (as 99-uboot does for uInitrd).
declare -g NAME_INITRD="initrd.img"

# one has to do this to get a non-legacy initrd image (vendor/factory u-boot can't read legacy image)
function post_family_tweaks_bsp__mekotronics_r35_initrd_img_symlink() {
	display_alert "$BOARD" "initramfs hook: /boot/initrd.img symlink for extlinux" "info"
	: "${destination:?destination is not set}"
	mkdir -p "${destination}/etc/initramfs/post-update.d"
	cat <<- 'INITRD_IMG_SYMLINK' > "${destination}/etc/initramfs/post-update.d/98-initrd-img-symlink"
		#!/bin/sh -e
		# $1 = kernel version, $2 = path of the initrd just generated
		echo "update-initramfs: Armbian: Symlinking $(basename "$2") to /boot/initrd.img" >&2
		ln -sfv "$(basename "$2")" /boot/initrd.img
		exit 0
	INITRD_IMG_SYMLINK
	chmod 755 "${destination}/etc/initramfs/post-update.d/98-initrd-img-symlink"
}

# SDIO WiFi/BT is a Seekwave SV6160LITE (SWT6621S), not the AP6275S the factory DT names: the driver is built with the
# vendor kernel (drivers_network.sh, driver_swt6621s) and autoloads by SDIO/platform alias. Firmware is in armbian-firmware
# as seekwave/<name>.mekotronics,r35.<ext>, which the driver finds by itself, before the generic names.

# armbian-firmware's qcom/ (~330 MiB: Qualcomm laptop/phone SoCs) is useless here: drop it from the image. The next
# armbian-firmware upgrade puts it back.
function post_customize_image__mekotronics_r35_drop_qcom_firmware() {
	display_alert "$BOARD" "dropping /usr/lib/firmware/qcom from the image" "info"
	rm -rf "${SDCARD:?}/usr/lib/firmware/qcom"
}

# Predictable interface names: the DT's ethernet0 alias makes the FEPHY end0.
function post_family_config__mekotronics_r35_predictable_ifnames_extlinux() {
	declare -g MAIN_CMDLINE="${MAIN_CMDLINE/ net.ifnames=0/}"
}
