# @description Installs `armbian-firstrun-gui`, the first-run setup, from the Armbian APT repository: the text wizard on the console of CLI images, the graphical wizard on desktop images. Only a version with the text wizard (0.1.10 or newer); else `armbian-firstlogin` keeps its prompts. The repository has the package only for some releases and architectures.

# The Armbian repository is enabled in this hook only, not at the image stage before it.
function post_armbian_repo_customize_image__install_armbian_firstrun_gui() {
	[[ "${PACKAGE_LIST_RM}" == *armbian-firstrun-gui* ]] && return 0
	declare candidate
	candidate=$(LC_ALL=C chroot "${SDCARD}" apt-cache policy armbian-firstrun-gui 2> /dev/null | sed -n 's/^ *Candidate: //p')
	if [[ -z "${candidate}" || "${candidate}" == "(none)" ]]; then
		display_alert "armbian-firstrun-gui" "not in the repository for ${RELEASE}/${ARCH}: armbian-firstlogin keeps its prompts" "info"
		return 0
	fi
	if ! dpkg --compare-versions "${candidate}" ge 0.1.10; then
		display_alert "armbian-firstrun-gui" "${candidate} has no text wizard (0.1.10 or newer): armbian-firstlogin keeps its prompts" "wrn"
		return 0
	fi
	chroot_sdcard_apt_get_install armbian-firstrun-gui
	# INSTALL_CLONE_SUPPORTED (default "yes", main-config.sh): the wizard can copy the system to another drive.
	# Elsewhere the resize runs at boot, as before.
	if [[ "${INSTALL_CLONE_SUPPORTED:-no}" != "yes" ]]; then
		display_alert "armbian-firstrun-gui" "no copy to another drive on ${BOARD}: resize at boot" "info"
		return 0
	fi
	# The first login resizes the root filesystem: the wizard can still copy the small image to another drive.
	touch "${SDCARD}/root/.defer_rootfs_resize"
	# GRUB images grow the root partition in the initramfs (growroot). Switch it off until then.
	# The same check as armbian-resize-filesystem.
	if [[ -f "${SDCARD}/usr/share/initramfs-tools/hooks/growroot" || -f "${SDCARD}/usr/share/initramfs-tools/scripts/local-bottom/growroot" ]]; then
		touch "${SDCARD}/etc/growroot-disabled" "${SDCARD}/root/.defer_rootfs_growroot"
	fi
}
