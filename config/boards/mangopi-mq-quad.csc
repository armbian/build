# Allwinner H616 quad core 1GB DDR3 RAM, AXP313A PMIC, RTL8723DS WiFi
BOARD_NAME="MQ-Quad"
BOARD_VENDOR="mangopi"
BOARDFAMILY="sun50iw9"
BOARD_MAINTAINER="frontesque"
INTRODUCED="2022"
BOOTCONFIG="orangepi_zero2_defconfig"
SERIALCON="ttyS0"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
FORCE_BOOTSCRIPT_UPDATE="yes"
OVERLAY_PREFIX="sun50i-h616"
BOOT_FDT_FILE="sun50i-h616-bigtreetech-pi.dtb"
HAS_VIDEO_OUTPUT="yes"

function post_config_uboot_target__mangopi_mq_quad_uboot_config() {
	display_alert "$BOARD" "u-boot: AXP313A PMIC (1.5V DDR3), BTT Pi DTB, broken-cd" "info"
	run_host_command_logged scripts/config \
		--set-str CONFIG_DEFAULT_DEVICE_TREE "allwinner/sun50i-h616-bigtreetech-pi" \
		--set-str CONFIG_OF_LIST "allwinner/sun50i-h616-bigtreetech-pi" \
		--disable CONFIG_AXP305_POWER \
		--enable CONFIG_AXP313_POWER \
		--set-val CONFIG_AXP_DCDC3_VOLT 1500 \
		--enable CONFIG_MMC_BROKEN_CD \
		--set-val CONFIG_SYS_I2C_SPEED 100000 \
		--disable CONFIG_SPL_SPI_SUNXI \
		--disable CONFIG_SPI_FLASH_MACRONIX \
		--disable CONFIG_SPL_SUNXI_LED_STATUS \
		--disable CONFIG_SUN8I_EMAC
}

function image_specific_armbian_env_ready__mangopi_mq_quad_kernel_addr() {
	display_alert "$BOARD" "Set kernel_addr_r=0x40200000 in armbianEnv.txt" "info"
	run_host_command_logged echo "kernel_addr_r=0x40200000" ">>" "${SDCARD}/boot/armbianEnv.txt"
}
