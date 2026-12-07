# Rockchip RK3588 octa core 4/8/16GB RAM SoC SPI NVMe 2x USB2 2x USB3 2x HDMI
BOARD_NAME="Orange Pi 5 Max"
BOARD_VENDOR="xunlong"
BOARDFAMILY="rockchip-rk3588"
BOARD_MAINTAINER=""
INTRODUCED="2024"
BOOTCONFIG="orangepi-5-max-rk3588_defconfig"
KERNEL_TARGET="vendor,current,edge"
KERNEL_TEST_TARGET="vendor,edge"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3588-orangepi-5-max.dtb"
BOOT_SCENARIO="spl-blobs"
BOOT_SUPPORT_SPI="yes"
BOOT_SPI_RKSPI_LOADER="yes"
IMAGE_PARTITION_TABLE="gpt"
enable_extension "bcmdhd"
BCMDHD_TYPE="sdio"

# Mainline U-Boot for edge kernel
function post_family_config_branch_edge__orangepi5max_use_mainline_uboot() {
	display_alert "$BOARD" "Mainline U-Boot overrides for $BOARD - $BRANCH" "info"
	unset BOOT_FDT_FILE
	declare -g BOOTCONFIG="orangepi-5-max-rk3588_defconfig"
	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2025.04"
	declare -g BOOTPATCHDIR="v2025.04"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin u-boot-rockchip-spi.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd # disable stuff from rockchip64_common; we're using binman here which does all the work already

	# Just use the binman-provided u-boot-rockchip.bin, which is ready-to-go
	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}

	function write_uboot_platform_mtd() {
		flashcp -v -p "$1/u-boot-rockchip-spi.bin" /dev/mtd0
	}
}

function post_family_tweaks__orangepi5max_naming_audios() {
	display_alert "$BOARD" "Renaming orangepi5max audios" "info"

	mkdir -p $SDCARD/etc/udev/rules.d/
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-hdmi0-sound", ENV{SOUND_DESCRIPTION}="HDMI0 Audio"' > $SDCARD/etc/udev/rules.d/90-naming-audios.rules
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-hdmi1-sound", ENV{SOUND_DESCRIPTION}="HDMI1 Audio"' >> $SDCARD/etc/udev/rules.d/90-naming-audios.rules
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-es8388-sound", ENV{SOUND_DESCRIPTION}="ES8388 Audio"' >> $SDCARD/etc/udev/rules.d/90-naming-audios.rules

	return 0
}

function post_family_config__orangepi5max_bluetooth_packages() {
	[[ "$BRANCH" != vendor* ]] && return 0
	add_packages_to_image rfkill bluez
	return 0
}

function post_family_tweaks_bsp__orangepi5max_bluetooth() {
	[[ "$BRANCH" != vendor* ]] && return 0
	display_alert "$BOARD" "Installing ap6611s-bluetooth.service" "info"

	# The vendor device tree binds hci_uart_bcm to UART7 through serdev, so there is
	# no /dev/ttyS7 for the patchram loader. The service powers the chip up
	# through rfkill and probes hci_uart_bcm again, which loads the firmware.
	install -D -m 755 "$SRC/packages/bsp/orangepi5-max/orangepi5max-bluetooth-init" "$destination/usr/libexec/orangepi5max-bluetooth-init"
	install -D -m 644 "$SRC/packages/bsp/orangepi5-max/ap6611s-bluetooth.service" "$destination/lib/systemd/system/ap6611s-bluetooth.service"
	return 0
}

function post_family_tweaks__orangepi5max_enable_bluetooth_service() {
	# Mainline kernels use the hci_bcm SerDev driver.
	[[ "$BRANCH" != vendor* ]] && return 0

	display_alert "$BOARD" "Enabling ap6611s-bluetooth.service" "info"
	chroot_sdcard systemctl enable ap6611s-bluetooth.service
	return 0
}

# hci_bcm derives the firmware name from the board compatible string.
function post_family_tweaks_bsp__orangepi5max_bt_firmware_symlink() {
	[[ "$BRANCH" == vendor* ]] && return 0
	display_alert "$BOARD" "Creating BT firmware symlink for hci_bcm" "info"
	mkdir -p "$destination/lib/firmware/brcm"
	ln -sf SYN43711A0.hcd "$destination/lib/firmware/brcm/BCM.xunlong,orangepi-5-max.hcd"
	return 0
}
