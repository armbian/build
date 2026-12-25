# Rockchip RK3308B-S quad core 512MB RAM 32GB eMMC 100MbE SDIO Wi-Fi 480x272 RGB display
# Derived from factory 02.04 DTB (rk-kernel.dtb / q2.dts).
# Debug UART: UART3 M1 (0xff0d0000, 115200n8)
# Toolhead MCU UART: UART4 (0xff0e0000, 500000n8)

BOARD_NAME="Q2 (X-9-1)"
BOARD_VENDOR="qidi"
BOARDFAMILY="rockchip64"
BOARD_MAINTAINER="dkuku"
INTRODUCED="2026"

BOOT_SOC="rk3308"
BOOTCONFIG="qidi-q2-rk3308_defconfig"
BOOT_FDT_FILE="rockchip/rk3308-qidi-q2.dtb"

KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"

DEFAULT_CONSOLE="both"
SERIALCON="ttyS3"
HAS_VIDEO_OUTPUT="yes"
MODULES_BLACKLIST="analogix_dp dw_mipi_dsi dw_hdmi gpu_sched lima hantro_vpu panfrost"

BOOTBRANCH_BOARD="tag:v2026.10"
BOOTPATCHDIR="v2026.10"
BOOT_SCENARIO="binman"
BOOTFS_TYPE="ext4"
IMAGE_PARTITION_TABLE="gpt"

# rkbin-tools/rk33/ has no uart3_m1 blob (only v1.26 for uart3_m0), so use v2.07 uart0_m0
DDR_BLOB="rk33/rk3308_ddr_589MHz_uart0_m0_v2.07.bin"
BL31_BLOB="rk33/rk3308_bl31_v2.26.elf"

OVERLAY_PREFIX_BOARD="rk3308"
DEFAULT_OVERLAYS="bs"

function post_family_config__qidi_q2_boot() {
	declare -g BOOTSCRIPT="boot-rockchip64-ttyS3.cmd:boot.cmd"
}

function pre_install_kernel_debs__qidi_q2_defaults() {
	local env_file="${SDCARD}/boot/armbianEnv.txt"
	display_alert "$BOARD" "Set CMA size to 32MB for Qidi Q2 RGB display" "info"
	if grep -q '^extraargs=' "$env_file"; then
		if grep -q '^extraargs=.*\bcma=' "$env_file"; then
			sed -i 's|\(^extraargs=.*\)\bcma=[^[:space:]]*|\1cma=32M|' "$env_file"
		else
			sed -i 's|^extraargs=.*|& cma=32M|' "$env_file"
		fi
	else
		echo "extraargs=cma=32M" >> "$env_file"
	fi
	return 0
}
