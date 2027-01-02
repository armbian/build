#!/usr/bin/env bash
# @description Bluetooth and module loading for the AIC8800D80 (SDIO Wi-Fi 6, UART Bluetooth 5) of Sophgo SG200x / Milk-V Duo S boards. The driver is in the kernel (`CONFIG_AIC8800_SDK_SDIO`). Loads it at boot, checks that armbian-firmware has its firmware, and installs a Bluetooth attach service.

#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/
#
# Extension: sophgo-sg200x-aic8800
#
# The AIC8800D80 sits on sdhci1. The device tree powers it through wifi_pwrseq.
# The driver is in the kernel (CONFIG_AIC8800_SDK_SDIO), without preallocated RX
# buffers: the board has 512MB of RAM.
#

declare -g AIC8800_FW_DIR="/lib/firmware/aic8800/SDIO/aic8800D80"

# armbian-firmware installs the blobs before this hook runs. Check them.
function post_family_tweaks__sophgo_sg200x_aic8800_firmware() {
	declare fw_dir="${SDCARD}${AIC8800_FW_DIR}"

	display_alert "SG200x AIC8800" "checking firmware from armbian-firmware" "info"

	# aic8800_bsp_sdio uploads the first four, aic8800_fdrv_sdio reads the userconfig.
	# lmacfw_rf is for RF test mode only.
	declare fw_file
	for fw_file in fw_patch_table_8800d80_u02.bin fw_adid_8800d80_u02.bin \
		fw_patch_8800d80_u02.bin fmacfw_8800d80_u02.bin aic_userconfig_8800d80.txt; do
		[[ -f "${fw_dir}/${fw_file}" ]] ||
			exit_with_error "AIC8800 firmware missing from the rootfs" "${fw_dir}/${fw_file}"
	done
}

# Write to ${SDCARD} here, not in pre_umount_final_image: the rootfs is already
# copied to the image by then.
function post_family_tweaks__sophgo_sg200x_aic8800_modules_load() {
	display_alert "SG200x AIC8800" "loading the driver at boot" "info"

	mkdir -p "${SDCARD}/etc/modules-load.d"
	cat <<- 'EOF2' > "${SDCARD}/etc/modules-load.d/aic8800.conf"
		# Pulls in aic8800_bsp_sdio, which uploads the firmware, Bluetooth included.
		# udev would load it too, but aic8800-bluetooth.service needs it before.
		# Bluetooth works without aic8800_btlpm_sdio. It only adds an rfkill.
		aic8800_fdrv_sdio
	EOF2
}

# Bluetooth is an HCI H4 controller on uart4. aic8800_bsp_sdio uploads its patch.
# The BSP package installs the attach script and unit, so upgrades reach them.
function post_family_tweaks_bsp__sophgo_sg200x_aic8800_bluetooth() {
	display_alert "SG200x AIC8800" "installing Bluetooth attach service" "info"

	run_host_command_logged install -d -m 0755 "${destination}/usr/bin"
	run_host_command_logged install -m 0755 \
		"${SRC}/packages/bsp/sophgo-sg200x/usr/bin/aic8800-bluetooth" \
		"${destination}/usr/bin/aic8800-bluetooth"

	run_host_command_logged install -d -m 0755 "${destination}/usr/lib/systemd/system"
	run_host_command_logged install -m 0644 \
		"${SRC}/packages/bsp/sophgo-sg200x/usr/lib/systemd/system/aic8800-bluetooth.service" \
		"${destination}/usr/lib/systemd/system/aic8800-bluetooth.service"
}

function post_family_tweaks__sophgo_sg200x_aic8800_bluetooth_enable() {
	display_alert "SG200x AIC8800" "enabling Bluetooth attach service" "info"
	chroot_sdcard systemctl --no-reload enable aic8800-bluetooth.service
}
