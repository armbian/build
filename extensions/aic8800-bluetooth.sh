# @description Bluetooth for boards with an AIC8800 SDIO module, where Bluetooth is on a UART. Installs a service that attaches `AIC8800_BT_UART` (required, eg. `/dev/ttyS1`) with `hciattach`, and the BlueZ packages. Wi-Fi, USB modules and firmware need no extension: the driver is in the kernel (`CONFIG_AIC8800_SDK_*`) and armbian-firmware has the firmware.

function extension_prepare_config__aic8800_bluetooth() {
	[[ "${AIC8800_BT_UART}" =~ ^/dev/[A-Za-z0-9._-]+$ ]] ||
		exit_with_error "Extension: ${EXTENSION}: ${BOARD} - AIC8800_BT_UART must be a device under /dev, got '${AIC8800_BT_UART}'"
}

function post_family_config__aic8800_bluetooth_packages() {
	add_packages_to_image rfkill bluetooth bluez bluez-tools
}

function post_family_tweaks_bsp__aic8800_bluetooth_service() {
	display_alert "Extension: ${EXTENSION}: ${BOARD}" "AIC8800 Bluetooth on ${AIC8800_BT_UART}" "info"
	: "${destination:?destination is not set}"

	# bluetooth.service needs /sys/class/bluetooth before aic-bluetooth runs
	# aic-bluetooth unblocks the rfkill of aic8800_btlpm_sdio, which waits for the firmware upload
	run_host_command_logged mkdir -p "${destination}/etc/modules-load.d"
	printf '%s\n' hidp rfcomm bnep aic8800_btlpm_sdio > "${destination}/etc/modules-load.d/aic8800-bluetooth.conf"

	run_host_command_logged install -D -m 0755 "${SRC}/packages/bsp/aic8800/aic-bluetooth" "${destination}/usr/bin/aic-bluetooth"
	run_host_command_logged sed -i "'s|/dev/ttyS1|${AIC8800_BT_UART}|g'" "${destination}/usr/bin/aic-bluetooth"
	run_host_command_logged install -D -m 0644 "${SRC}/packages/bsp/aic8800/aic-bluetooth.service" "${destination}/usr/lib/systemd/system/aic-bluetooth.service"
}

function post_family_tweaks__aic8800_bluetooth_enable_service() {
	display_alert "Extension: ${EXTENSION}: ${BOARD}" "enabling the AIC8800 Bluetooth service" "info"
	chroot_sdcard systemctl --no-reload enable aic-bluetooth.service
}
