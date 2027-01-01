# SPDX-License-Identifier: GPL-2.0

# Sourced by the qcom-uefi-phone extension after kernel installation.
function qcom_uefi_phone_build_recovery_image() {
	local recovery_common="${SRC}/packages/bsp/usb-gadget-network/recovery"
	local recovery_src="${SRC}/packages/bsp/${BOARD}/recovery"
	local recovery_name="${QCOM_UEFI_DEVICE}-recovery"
	local recovery_module_dir
	local -a recovery_modules=()
	for recovery_module_dir in "${MOUNT}/lib/modules/${IMAGE_INSTALLED_KERNEL_VERSION}" \
		"${MOUNT}/lib/modules/${IMAGE_INSTALLED_KERNEL_VERSION}"-*; do
		[[ -d "${recovery_module_dir}" ]] && recovery_modules+=("${recovery_module_dir}")
	done
	[[ ${#recovery_modules[@]} -eq 1 ]] ||
		exit_with_error "Recovery requires one installed kernel" "${IMAGE_INSTALLED_KERNEL_VERSION}"

	local recovery_version="${recovery_modules[0]##*/}"
	local uboot_dir="/usr/lib/linux-u-boot-${BRANCH}-${BOARD}"
	local recovery_work recovery_chroot
	deploy_qemu_binary_to_chroot "${MOUNT}" "${recovery_name}"
	mount_chroot "${MOUNT}/"
	recovery_work=$(mktemp -d "${MOUNT}/tmp/${recovery_name}.XXXXXX")
	recovery_chroot="${recovery_work#"${MOUNT}"}"
	install -m755 "${recovery_common}/build-initramfs.sh" "${recovery_common}/init" "${recovery_work}/"
	chroot_custom "${MOUNT}" /bin/bash "${recovery_chroot}/build-initramfs.sh" \
		"${recovery_version}" "${recovery_chroot}/initrd.gz"

	local -a ukify_args=(
		build --stub="${MOUNT}/boot/vmlinuz-${recovery_version}" --initrd="${recovery_work}/initrd.gz"
		--cmdline="rdinit=/init ${QCOM_UEFI_DEVICE}.recovery=1 console=tty0"
		--output="${recovery_work}/recovery.efi"
	)
	run_host_command_logged ukify "${ukify_args[*]@Q}"
	run_host_command_logged python3 "${recovery_src}/bundle-uboot.py" --uki \
		"${MOUNT}${uboot_dir}/u-boot-${BOARD}.img" "${recovery_work}/recovery.efi" \
		"${DESTIMG}/${version}.u-boot.img"

	qcom_uefi_phone_package_recovery "${recovery_work}" "armbian-${recovery_name}"
	chroot_custom "${MOUNT}" dpkg -i "${recovery_chroot}/recovery.deb"
	rm -rf "${recovery_work}"
	umount_chroot "${MOUNT}/"
	undeploy_qemu_binary_from_chroot "${MOUNT}" "${recovery_name}"
}

function qcom_uefi_phone_package_recovery() {
	local recovery_work="$1" virtual_package="$2"
	local package_name="${virtual_package}-${BRANCH}"
	local recovery_package recovery_deb recovery_hash package_version
	recovery_hash=$(sha256sum "${recovery_work}/recovery.efi" | cut -c1-12)
	# An explicit Debian revision keeps the timestamp in the upstream version after a hyphenated REVISION.
	package_version="${REVISION}+$(date -u +%Y%m%d%H%M%S).${recovery_hash}-1"
	recovery_package="${recovery_work}/package"
	mkdir -p "${recovery_package}/DEBIAN"
	install -Dm644 "${recovery_work}/recovery.efi" "${recovery_package}/usr/lib/${virtual_package}/recovery.efi"
	cat > "${recovery_package}/DEBIAN/control" <<- EOF
		Package: ${package_name}
		Version: ${package_version}
		Architecture: arm64
		Provides: ${virtual_package}
		Conflicts: ${virtual_package}
		Replaces: ${virtual_package}
		Maintainer: Armbian Developers <info@armbian.com>
		Description: Standalone ${QCOM_UEFI_MODEL} USB recovery snapshot
	EOF
	recovery_deb="${package_name}_${package_version}_arm64.deb"
	run_host_command_logged dpkg-deb -Zxz --build --root-owner-group "${recovery_package}" "${DEB_STORAGE}/${recovery_deb}"
	install -m644 "${DEB_STORAGE}/${recovery_deb}" "${recovery_work}/recovery.deb"
}
