# SPDX-License-Identifier: GPL-2.0

# Sourced by the board's final-image hook after kernel installation.
function elish_build_recovery_image() {
	local recovery_src="${SRC}/packages/bsp/xiaomi-elish/recovery"
	local recovery_common="${SRC}/packages/bsp/usb-gadget-network/recovery"
	local recovery_version recovery_module_dir
	local -a recovery_modules=()
	for recovery_module_dir in "${MOUNT}/lib/modules/${IMAGE_INSTALLED_KERNEL_VERSION}" \
		"${MOUNT}/lib/modules/${IMAGE_INSTALLED_KERNEL_VERSION}"-*; do
		[[ -d "${recovery_module_dir}" ]] && recovery_modules+=("${recovery_module_dir}")
	done
	if [[ ${#recovery_modules[@]} != 1 ]]; then
		exit_with_error "Recovery requires one installed kernel" "${IMAGE_INSTALLED_KERNEL_VERSION}"
	fi
	recovery_version="${recovery_modules[0]##*/}"
	local recovery_work recovery_chroot recovery_package recovery_deb recovery_hash recovery_stamp
	local recovery_lib="/usr/lib/linux-u-boot-${BRANCH}-${BOARD}"
	deploy_qemu_binary_to_chroot "${MOUNT}" "elish-recovery"
	mount_chroot "${MOUNT}/"
	recovery_work=$(mktemp -d "${MOUNT}/tmp/elish-recovery.XXXXXX")
	recovery_chroot="${recovery_work#"${MOUNT}"}"
	install -m755 "${recovery_common}/build-initramfs.sh" "${recovery_common}/init" "${recovery_work}/"
	chroot_custom "${MOUNT}" /bin/bash "${recovery_chroot}/build-initramfs.sh" \
		"${recovery_version}" "${recovery_chroot}/initrd.gz"
	local -a ukify_args=(
		build --stub="${MOUNT}/boot/vmlinuz-${recovery_version}" --initrd="${recovery_work}/initrd.gz"
		--cmdline="rdinit=/init elish.recovery=1 console=tty0"
		--output="${recovery_work}/recovery.efi"
	)
	run_host_command_logged ukify "${ukify_args[*]@Q}"
	run_host_command_logged python3 "${recovery_src}/bundle-uboot.py" --uki \
		"${MOUNT}${recovery_lib}/u-boot-xiaomi-elish.img" "${recovery_work}/recovery.efi" \
		"${DESTIMG}/${version}.u-boot.img"

	# Keep the recovery snapshot across native U-Boot package upgrades.
	recovery_hash=$(sha256sum "${recovery_work}/recovery.efi" | cut -c1-12)
	recovery_stamp=$(date -u +%Y%m%d%H%M%S)
	recovery_package="${recovery_work}/package"
	mkdir -p "${recovery_package}/DEBIAN" "${recovery_package}${recovery_lib}"
	install -m644 "${recovery_work}/recovery.efi" "${recovery_package}${recovery_lib}/recovery.efi"
	cat > "${recovery_package}/DEBIAN/control" <<- EOF
		Package: armbian-elish-recovery
		Version: ${REVISION}+${recovery_version}.${recovery_stamp}.${recovery_hash}
		Architecture: arm64
		Maintainer: Armbian Developers <info@armbian.com>
		Depends: linux-u-boot-xiaomi-elish-edge, python3
		Description: Standalone Xiaomi Elish USB recovery snapshot
	EOF
	recovery_deb="armbian-elish-recovery_${REVISION}+${recovery_version}.${recovery_stamp}.${recovery_hash}_arm64.deb"
	run_host_command_logged dpkg-deb -Zxz --build --root-owner-group "${recovery_package}" "${DEB_STORAGE}/${recovery_deb}"
	install -m644 "${DEB_STORAGE}/${recovery_deb}" "${recovery_work}/recovery.deb"
	chroot_custom "${MOUNT}" dpkg -i "${recovery_chroot}/recovery.deb"
	rm -rf "${recovery_work}"
	umount_chroot "${MOUNT}/"
	undeploy_qemu_binary_from_chroot "${MOUNT}" "elish-recovery"
}
