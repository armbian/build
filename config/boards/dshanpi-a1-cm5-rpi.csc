# Rockchip RK3576 octa core 4-16GB RAM eMMC GbE WiFi/BT
BOARD_NAME="DshanPi A1 CM5 RPi IO"
BOARDFAMILY="rk35xx"
BOARD_MAINTAINER="sckiyo"
BOARD_VENDOR="100ask"
INTRODUCED="2026"
BOOTCONFIG="dshanpi-a1-cm5-rk3576_defconfig"
BOOT_SCENARIO="spl-blobs"
KERNEL_TARGET="edge,current"
KERNEL_TEST_TARGET="edge"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3576-100ask-dshanpi-a1-cm5-rpi.dtb"
IMAGE_PARTITION_TABLE="gpt"

DSHANPI_AIC8800_ENABLE="${DSHANPI_AIC8800_ENABLE:-yes}"

if [[ "${DSHANPI_AIC8800_ENABLE}" == "yes" ]]; then
	enable_extension "radxa-aic8800"
	AIC8800_TYPE="sdio"
	AIC8800_MODPROBE_OPTIONS="options aic8800_fdrv_sdio aicwf_dbg_level=0 custregd=0 ps_on=0"
	AIC8800_SDIO_BT="yes"
	AIC8800_BT_UART="/dev/ttyS7"
	PACKAGE_LIST_BOARD="rfkill bluetooth bluez bluez-tools"
fi

function post_family_config__dshanpi_a1_cm5_use_mainline_uboot() {
	display_alert "$BOARD" "Using mainline U-Boot for $BOARD / $BRANCH" "info"

	BOOT_SCENARIO="tpl-blob-atf-mainline"
	prepare_boot_configuration

	declare -g ATFBRANCH="tag:v2.16.0"
	declare -g ATFPATCHDIR="atf-rockchip64/v2.16"

	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"

	# On RK3576, the BootROM places its SDMMC DMA buffer over BootROM state in SRAM.
	# FlashBoost moves that buffer before DDR init so microSD card boot works.
	# Make needs the DDR blob to build idbloader.img.
	# boot_merger then rebuilds idbloader.img with FlashBoost.
	declare -g UBOOT_TARGET_MAP="BL31=bl31.elf ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;idbloader.img u-boot.itb"

	# The family write_uboot_platform writes u-boot-rockchip.bin.
	# u-boot-rockchip.bin omits FlashBoost.
	unset write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/idbloader.img" "of=$2" seek=64 conv=notrunc status=none
		dd "if=$1/u-boot.itb" "of=$2" seek=16384 conv=notrunc status=none
	}
}
