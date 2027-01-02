# Rockchip RK3399Pro hexa core NPU 4-8GB SoC GBe eMMC USB3 PCIe
BOARD_NAME="Rockpi N10"
BOARD_VENDOR="radxa"
BOARDFAMILY="rockchip64"
BOARD_MAINTAINER=""
INTRODUCED="2019"
BOOTCONFIG="rock-pi-n10-rk3399pro_defconfig"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
BOOT_FDT_FILE="rockchip/rk3399pro-rock-pi-n10.dtb"
# Application processor DDR blob, as in Rockchip RKBOOT/RK3399PROMINIALL.ini. The family default is the NPU blob.
DDR_BLOB="rk33/rk3399pro_ddr_800MHz_v1.30.bin"
source "${SRC}/config/sources/vendors/radxa/rk3399-uboot.conf.sh"
