# Rockchip RK3576 SoC octa core 4GB LPDDR5 32GB eMMC GbE USB3 WiFi6 BT HDMI-IN LVDS
BOARD_NAME="HD-3576V"
BOARD_VENDOR="huidu"
BOARDFAMILY="rk35xx"
BOARD_MAINTAINER="liamhnam"
INTRODUCED="2026"
BOOTCONFIG="huidu-hd3576v-rk3576_defconfig"
# vendor 6.1 only: RK628 (HDMI-IN + LVDS/GVI bridge), NPU, MPP, Mali need the Rockchip BSP kernel
KERNEL_TARGET="vendor"
KERNEL_TEST_TARGET="vendor"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3576-huidu-hd3576v.dtb"
# overlays=panel-vbo-4k | uart7-rs485 | uart9-rs485  (in /boot/armbianEnv.txt)
OVERLAY_PREFIX_BOARD="huidu-hd3576v"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"

# WiFi6/BT: AIC8800D80 on SDIO (vendor 0xc8a1, device 0x0082/0x0182), BT over UART
enable_extension "radxa-aic8800"
AIC8800_TYPE="sdio"
AIC8800_SDIO_BT="yes"
AIC8800_BT_UART="/dev/ttyS4"
PACKAGE_LIST_BOARD="rfkill bluetooth bluez bluez-tools"

# Audio naming: on-board ES8388 codec (headphone/speaker), RK628 HDMI-IN capture.
# The SoC HDMI TX only feeds the RK628 LVDS/V-by-One bridge, so there is no HDMI audio card.
function post_family_tweaks__huidu_hd3576v_naming_audios() {
	display_alert "$BOARD" "Renaming huidu-hd3576v audios" "info"

	mkdir -p "${SDCARD}/etc/udev/rules.d/"
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-es8388-sound", ENV{SOUND_DESCRIPTION}="ES8388 Audio"' > "${SDCARD}/etc/udev/rules.d/90-naming-audios.rules"
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-hdmiin-sound", ENV{SOUND_DESCRIPTION}="HDMI-IN Audio"' >> "${SDCARD}/etc/udev/rules.d/90-naming-audios.rules"

	return 0
}

# BR/EDR pairing with Secure Connections fails on this AIC8800D80 firmware: the controller
# reports "Simple Pairing Complete: Authentication Failure" (seen with Windows and iOS peers).
# Legacy SSP pairs and bonds fine, so turn Secure Connections off in BlueZ.
function post_family_tweaks__huidu_hd3576v_bt_secure_connections() {
	[[ -f "${SDCARD}/etc/bluetooth/main.conf" ]] || return 0
	display_alert "$BOARD" "Disabling BlueZ Secure Connections (AIC8800 pairing)" "info"
	sed -i 's/^#\?SecureConnections *=.*/SecureConnections = off/' "${SDCARD}/etc/bluetooth/main.conf"
	return 0
}
