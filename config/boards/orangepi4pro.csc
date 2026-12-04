# Allwinner A733 octa core 2-16GB RAM GBE USB3 WiFi/BT NVMe eMMC
BOARD_NAME="Orange Pi 4 Pro"
BOARD_VENDOR="xunlong"
BOARDFAMILY="sun60iw2"
BOARD_MAINTAINER="shkolnik"
INTRODUCED="2025"
KERNEL_TARGET="vendor"
KERNEL_TEST_TARGET="vendor"
IMAGE_PARTITION_TABLE="msdos"

BOOT_FDT_FILE="allwinner/sun60i-a733-orangepi-4-pro.dtb"
SUNXI_BOOT0_SDCARD_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/boot0_sdcard_orangepi4pro.fex"
SUNXI_BOOT0_SPINOR_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/boot0_spinor_orangepi4pro.fex"
SUNXI_SYS_CONFIG_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/sys_config_orangepi.fex"

# AIC8800D80 combo: BT is UART HCI on ttyS1 and needs userspace bring-up
SUN60IW2_UART_BT="yes"

# Invalidate U-Boot cache if any of the blobs change
UBOOT_HASH_EXTRA="$(cat "${SUNXI_BOOT0_SDCARD_FEX}" "${SUNXI_BOOT0_SPINOR_FEX}" "${SUNXI_SYS_CONFIG_FEX}" | sha256sum | cut -d' ' -f1)"

# The 4 Pro has 16 MB SPI-NOR; support writing the bootloader to MTD
function write_uboot_platform_mtd() {
	local SCRIPT_DIR="$1"   # dir holding boot0_spinor.fex + boot_package.fex
	flash_erase /dev/mtd0 0 0
	mtd_debug write /dev/mtd0 0      "$(stat -c%s "$SCRIPT_DIR/boot0_spinor.fex")" "$SCRIPT_DIR/boot0_spinor.fex"
	mtd_debug write /dev/mtd0 262144 "$(stat -c%s "$SCRIPT_DIR/boot_package.fex")" "$SCRIPT_DIR/boot_package.fex"
	sync
}

# Board files: NVMe recovery in the initramfs, HDMI re-enable after hotplug, quiet console after boot,
# readable console font. Source: packages/bsp/orangepi4pro/
function post_family_tweaks__orangepi4pro() {
	display_alert "Orange Pi 4 Pro board tweaks" "${BOARD}" "info"
	local bsp="${SRC}/packages/bsp/orangepi4pro"

	# The kernel builds NVMe as a module. The initramfs needs all storage drivers.
	if [[ -f "${SDCARD}/etc/initramfs-tools/initramfs.conf" ]]; then
		sed -i 's/^MODULES=.*/MODULES=most/' "${SDCARD}/etc/initramfs-tools/initramfs.conf"
	fi
	run_host_command_logged install -D -m 0755 "${bsp}/a733-nvme-pcie-recover" "${SDCARD}/etc/initramfs-tools/scripts/local-top/a733-nvme-pcie-recover"

	# HDMI: the TV drops HPD at boot and the vendor driver leaves the output off. DPMS off/on enables it again.
	chroot_sdcard_apt_get_install libdrm-tests
	run_host_command_logged install -D -m 0755 "${bsp}/a733-hdmi-reenable" "${SDCARD}/usr/local/sbin/a733-hdmi-reenable"
	run_host_command_logged install -D -m 0644 "${bsp}/90-a733-hdmi-reenable.rules" "${SDCARD}/etc/udev/rules.d/90-a733-hdmi-reenable.rules"
	run_host_command_logged install -D -m 0644 "${bsp}/a733-hdmi-reenable.service" "${SDCARD}/etc/systemd/system/a733-hdmi-reenable.service"
	chroot_sdcard systemctl --no-reload enable a733-hdmi-reenable.service

	# Only warnings and errors on the console after boot. Vendor drivers are noisy.
	run_host_command_logged install -D -m 0644 "${bsp}/20-a733-console-loglevel.conf" "${SDCARD}/etc/sysctl.d/20-a733-console-loglevel.conf"

	# Large console font: the 1080p console is readable on a TV. Value taken from the working board.
	[[ -f "${SDCARD}/etc/default/console-setup" ]] && sed -i 's/^FONTFACE=.*/FONTFACE="DejaVuBold"/; s/^FONTSIZE=.*/FONTSIZE="20x36"/' "${SDCARD}/etc/default/console-setup"
	return 0
}

# The family sets BOOTENV_FILE after the board file is read. Override it here.
function post_family_config__orangepi4pro_bootenv() {
	declare -g BOOTENV_FILE="orangepi4pro.txt"
}
