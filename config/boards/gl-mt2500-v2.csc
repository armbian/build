# MediaTek MT7981B dual core 1GB RAM 8GB eMMC 2.5G PHY USB3
BOARD_NAME="GL-MT2500 v2"
BOARD_VENDOR="gl.inet"
BOARDFAMILY="filogic"
BOARD_MAINTAINER="JiaY-shi"
INTRODUCED="2022"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
BOOT_SOC="mt7981"
BOOTCONFIG="mt7981_glinet_gl-mt2500_defconfig"
BOOT_FDT_FILE="mediatek/mt7981b-glinet-gl-mt2500-v2.dtb"
SRC_EXTLINUX="yes"
SRC_CMDLINE="console=ttyS0,115200n8 rootwait rootdelay=10 cgroup_enable cgroup_memory=1 init=/sbin/init"
HAS_VIDEO_OUTPUT="no"

function post_family_tweaks_bsp__gl_mt2500_v2_airoha_firmware_in_initrd() {
	display_alert "Adding to bsp-cli" "${BOARD}: Airoha EN8811H firmware in initrd" "info"
	declare file_added_to_bsp_destination
	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/hooks/gl-mt2500-v2-firmware" <<- 'FIRMWARE_HOOK'
		#!/bin/bash
		[[ "$1" == "prereqs" ]] && exit 0
		. /usr/share/initramfs-tools/hook-functions
		add_firmware "airoha/EthMD32.dm.bin"
		add_firmware "airoha/EthMD32.DSP.bin"
	FIRMWARE_HOOK
	run_host_command_logged chmod -v +x "${file_added_to_bsp_destination}"
}

function post_family_tweaks_bsp__gl_mt2500_v2_usb_modules_in_initrd() {
	display_alert "Adding to bsp-cli" "${BOARD}: USB rootfs modules in initrd" "info"
	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/modules" <<- 'EXTRA_MODULES'
		xhci-mtk-hcd
		xhci-hcd
		usb-storage
		uas
		sd_mod
	EXTRA_MODULES
}
