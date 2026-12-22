#!/usr/bin/env bash
# @description Build and package U-Boot for Qualcomm devices that boot GRUB from UFS via Android ABL.
enable_extension "grub-ufs"

# GRUB clears BOOTCONFIG and BOOTSOURCE. Configure the preceding ABL payload afterwards.
function extension_prepare_config__900_qcom_uefi_phone_uboot() {
	declare -g BOOTCONFIG="qcom_defconfig"
	declare -g BOOTSOURCE="${MAINLINE_UBOOT_SOURCE}"
	declare -g BOOTBRANCH="${QCOM_UEFI_UBOOT_REF}"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g BOOTPATCHDIR="u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="all;;u-boot-${BOARD}.img"
	declare -g ATFSOURCE="none" # ABL already supplies the secure firmware.

	# The U-Boot artifact hashes packaging hooks, but not their inputs or the embedded postinst.
	local bsp="${SRC}/packages/bsp/${BOARD}" file hash_files hash_functions
	local -a inputs=("${bsp}/${QCOM_UEFI_DEVICE}-install-uboot" "${bsp}/recovery/bundle-uboot.py")
	for file in "${QCOM_UEFI_UBOOT_HASH_FILES[@]}"; do
		inputs+=("${bsp}/${file}")
	done
	calculate_hash_for_files "${inputs[@]}"
	calculate_hash_for_function_bodies qcom_uefi_phone_uboot_postinst
	declare -g UBOOT_HASH_EXTRA="${hash_files}:${hash_functions}"
}

function add_host_dependencies__qcom_uefi_phone_uboot() {
	EXTRA_BUILD_DEPS+=("build-tools::mkbootimg" "build-tools::xxd")
}

function post_config_uboot_target__qcom_uefi_phone() {
	run_host_command_logged make "${CTHREADS}" "CROSS_COMPILE=${UBOOT_COMPILER}" qcom-phone.config "${BOARD}.config"
}

function pre_package_uboot_image__qcom_uefi_phone() {
	local bsp="${SRC}/packages/bsp/${BOARD}"
	install -Dm755 "${bsp}/${QCOM_UEFI_DEVICE}-install-uboot" "${destination}/usr/sbin/${QCOM_UEFI_DEVICE}-install-uboot"
	install -Dm755 "${bsp}/recovery/bundle-uboot.py" "${destination}/usr/lib/u-boot/${QCOM_UEFI_DEVICE}-bundle-uboot.py"
	uboot_package_depends=python3
	postinst_functions+=(qcom_uefi_phone_uboot_postinst)
}

function qcom_uefi_phone_uboot_postinst() {
	if [[ "${uboot_write_status:-0}" != 0 ]]; then
		exit "${uboot_write_status}"
	fi
}
