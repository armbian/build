# Shared vendor-next U-Boot: one v5 tree for all boards.
# SoC differences here; board bits (BOOTCONFIG) derive from BOARD.

function fetch_sources_tools__seeed_rkbin_official() {
	[[ "${BRANCH}" == "vendor-next" ]] || return 0
	fetch_from_repo "https://github.com/rockchip-linux/rkbin.git" "rkbin-tools-official" "branch:master"
}

function post_family_config__seeed_vendor_next_uboot() {
	[[ "${BRANCH}" == "vendor-next" ]] || return 0
	display_alert "seeed vendor-next u-boot" "rockchip-linux/u-boot @ v5 for ${BOARD}" "info"

	declare -g BOOTCONFIG="${BOARD}_defconfig"
	declare -g BOOTSOURCE="https://github.com/rockchip-linux/u-boot.git"
	declare -g BOOTBRANCH="${SEEED_NEXT_UBOOT_BRANCH:-"branch:v5"}"
	declare -g BOOTPATCHDIR="u-boot-seeed/rockchip-v5"

	case "${BOOT_SOC}" in
		rk3576)
			declare -g DDR_BLOB="bin/rk35/rk3576_ddr_lp4_2112MHz_lp5_2736MHz_v1.13.bin"
			declare -g BL31_BLOB="bin/rk35/rk3576_bl31_v1.25.elf"
			;;
		rk3588)
			declare -g DDR_BLOB="bin/rk35/rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin"
			declare -g BL31_BLOB="bin/rk35/rk3588_bl31_v1.56.elf"
			;;
		*)
			exit_with_error "vendor-next u-boot: unsupported BOOT_SOC '${BOOT_SOC}'"
			;;
	esac

	# family RKBIN_DIR is the armbian mirror; v5 blobs come from official rkbin
	declare -g RKBIN_DIR="$SRC/cache/sources/rkbin-tools-official"
	# 6.12 kernel ships vendor wifi in-tree; harness copies would collide
	declare -g EXTRAWIFI="no"

	# SPL loads the FIT from sector 0x4000; the postprocess hook builds the pieces
	local secure_tee_make_var=""
	if [[ "${RK_OPTEE_BOOT_ENABLE:-no}" == "yes" || "${RK_SECURE_UBOOT_ENABLE:-no}" == "yes" ]]; then
		secure_tee_make_var="TEE=tee.bin"
	fi
	# rkspi_loader.img only exists for BOOT_SUPPORT_SPI boards
	local uboot_artifacts="idbloader.img u-boot.itb"
	[[ "${BOOT_SUPPORT_SPI:-no}" == "yes" ]] && uboot_artifacts+=" rkspi_loader.img"
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB} ${secure_tee_make_var};;${uboot_artifacts}"
}
