# Rockchip RK3399 hexa core 4GB RAM 16GB eMMC GBE USB3 HDMI WiFi/BT
BOARD_NAME="ABPC-4200"
BOARD_VENDOR="prodvx"
BOARDFAMILY="rockchip64"
BOARD_MAINTAINER=""
INTRODUCED="2022"
BOOTCONFIG="abpc-4200-rk3399_defconfig"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
BOOT_FDT_FILE="rockchip/rk3399-abpc-4200.dtb"
# The vendor loader on the eMMC starts an SD card only with this layout.
BOOT_SCENARIO="only-blobs"
# The vendor loader runs the RAM at 856 MHz, not 933 MHz.
DDR_BLOB="rk33/rk3399_ddr_800MHz_v1.27.bin"
ASOUND_STATE="asound.state.rt5640"
