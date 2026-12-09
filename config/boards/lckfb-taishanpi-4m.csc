# Rockchip RK3588 octa core, dual GbE, eMMC, microSD, USB3 and two HDMI outputs
BOARD_NAME="TaishanPi 4M"
BOARD_VENDOR="jlclab"
BOARDFAMILY="rockchip-rk3588"
BOARD_MAINTAINER=""
INTRODUCED="2026"
BOOTCONFIG="lckfb-tspi-4m-rk3588_defconfig"
KERNEL_TARGET="vendor,edge"
KERNEL_TEST_TARGET="vendor,edge"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3588-lckfb-tspi-4m.dtb"
SERIALCON="ttyS2"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
OVERLAY_PREFIX_BOARD="lckfb-tspi-4m"
# The onboard HYM8563 supplies the system clock at boot.
PACKAGE_LIST_BOARD_REMOVE="fake-hwclock"

# Mainline U-Boot for both branches (vendor and edge); the board is not in
# the vendor U-Boot.
function post_family_config__lckfb_taishanpi_4m_use_mainline_uboot() {
	display_alert "$BOARD" "Using mainline U-Boot for $BOARD / $BRANCH" "info"

	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin"

	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}
}
