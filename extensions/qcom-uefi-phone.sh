#!/usr/bin/env bash
# @description Build U-Boot, USB recovery and partition images for Qualcomm devices that boot GRUB from UFS via Android ABL.
enable_extension "grub-ufs"

# GRUB clears BOOTCONFIG and BOOTSOURCE. Configure the preceding ABL payload afterwards.
function extension_prepare_config__900_qcom_uefi_phone_uboot() {
	declare -g BOOTCONFIG="qcom_defconfig"
	declare -g BOOTSOURCE="${MAINLINE_UBOOT_SOURCE}"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g BOOTPATCHDIR="u-boot-qcom-uefi-phone u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="all;;u-boot-${BOARD}.img"
	declare -g ATFSOURCE="none" # ABL already supplies the secure firmware.

	# The U-Boot artifact hashes packaging hooks, but not their inputs or the embedded postinst.
	local bsp="${SRC}/packages/bsp/${BOARD}" file hash_files hash_functions
	local -a inputs=("${bsp}/${QCOM_UEFI_DEVICE}-install-uboot" "${bsp}/recovery/bundle-uboot.py")
	inputs+=("${SRC}/packages/bsp/qcom-uefi-phone/write-boot-slot.sh")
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
	install -Dm644 "${SRC}/packages/bsp/qcom-uefi-phone/write-boot-slot.sh" "${destination}/usr/lib/u-boot/qcom-write-boot-slot.sh"
	uboot_package_depends=python3
	postinst_functions+=(qcom_uefi_phone_uboot_postinst)
}

function qcom_uefi_phone_uboot_postinst() {
	if [[ "${uboot_write_status:-0}" != 0 ]]; then
		exit "${uboot_write_status}"
	fi
}

# The image build normally disables the Armbian repository that supplies unudhcpd.
function qcom_uefi_phone_install_packages() {
	local armbian_sources="${SDCARD}/etc/apt/sources.list.d/armbian.sources"
	local restore_repo=no result=0
	if [[ -f "${armbian_sources}.disabled" ]]; then
		mv -- "${armbian_sources}.disabled" "${armbian_sources}" || return
		restore_repo=yes
	fi

	# Restore the original source state even if all retries fail.
	{
		do_with_retries 3 chroot_sdcard_apt_get_update &&
			do_with_retries 3 chroot_sdcard_apt_get_install "$@"
	} || result=$?
	[[ "${restore_repo}" == yes ]] || return "${result}"
	mv -- "${armbian_sources}" "${armbian_sources}.disabled" || return
	[[ "${result}" -eq 0 ]] || return "${result}"
	do_with_retries 3 chroot_sdcard_apt_get_update
}

function post_family_tweaks_bsp__qcom_uefi_phone_usb_gadget() {
	local gadget_src="${SRC}/packages/bsp/usb-gadget-network"
	install -Dm755 "${gadget_src}/setup-usbgadget-network.sh" "${destination}/usr/local/bin/setup-usbgadget-network.sh"
	install -Dm755 "${gadget_src}/remove-usbgadget-network.sh" "${destination}/usr/local/bin/remove-usbgadget-network.sh"
	install -Dm644 "${gadget_src}/usbgadget-rndis.service" "${destination}/usr/lib/systemd/system/usbgadget-rndis.service"
	install -Dm755 "${gadget_src}/usb-gadget-initramfs-hook" "${destination}/etc/initramfs-tools/hooks/usb-gadget"
	install -Dm755 "${gadget_src}/usb-gadget-initramfs-premount" "${destination}/etc/initramfs-tools/scripts/init-premount/usb-gadget"
	install -Dm755 "${gadget_src}/dropbear" "${destination}/etc/initramfs-tools/scripts/init-premount/dropbear"
	install -Dm755 "${gadget_src}/kill-dropbear" "${destination}/etc/initramfs-tools/scripts/init-bottom/kill-dropbear"
}

function post_family_tweaks_bsp__900_qcom_uefi_phone_grub_slot() {
	# The GRUB cleanup removes files with uboot in their names.
	install -Dm755 "${SRC}/packages/blobs/grub/01_uboot_ab_slot" "${destination}/etc/grub.d/01_uboot_ab_slot"
	install -Dm644 "${SRC}/packages/blobs/grub/99-uboot-ab-slot.cfg" "${destination}/etc/default/grub.d/99-uboot-ab-slot.cfg"
}

function qcom_uefi_phone_enable_services() {
	chroot_sdcard systemctl enable qbootctl.service
	chroot_sdcard systemctl enable usbgadget-rndis.service
}

function pre_umount_final_image__950_qcom_uefi_phone_recovery() {
	# shellcheck source=packages/bsp/qcom-uefi-phone/recovery/build-image.sh
	source "${SRC}/packages/bsp/qcom-uefi-phone/recovery/build-image.sh"
	qcom_uefi_phone_build_recovery_image
}

function post_build_image__990_qcom_uefi_phone_publish_partition_images() {
	# grub-ufs has extracted the ESP and rootfs from the temporary GPT image.
	local image
	for image in u-boot efi rootfs; do
		[[ -s "${DESTIMG}/${version}.${image}.img" ]] ||
			exit_with_error "Missing ${QCOM_UEFI_MODEL} partition image" "${version}.${image}.img"
	done
	rm -- "${FINAL_IMAGE_FILE}" ||
		exit_with_error "Failed to remove temporary ${QCOM_UEFI_MODEL} GPT image" "${FINAL_IMAGE_FILE}"
}
