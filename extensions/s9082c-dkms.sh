# @description Installs the SmartChip S9082C / S9082xs (02E7:9082) Wi-Fi driver as a DKMS module for Amlogic TV boxes. Fetches driver source from armbian/s9082c-linux-driver and builds kernel module in chroot. Forces INSTALL_HEADERS=yes.

function extension_finish_config__install_kernel_headers_for_s9082c_dkms() {

	if [[ "${KERNEL_HAS_WORKING_HEADERS}" != "yes" ]]; then
		display_alert "Kernel version has no working headers package" "skipping s9082c dkms for kernel v${KERNEL_MAJOR_MINOR}" "warn"
		return 0
	fi
	declare -g INSTALL_HEADERS="yes"
	display_alert "Forcing INSTALL_HEADERS=yes; for use with s9082c dkms" "${EXTENSION}" "debug"
}

function post_install_kernel_debs__install_s9082c_dkms_package() {

	[[ "${INSTALL_HEADERS}" != "yes" ]] || [[ "${KERNEL_HAS_WORKING_HEADERS}" != "yes" ]] || [[ "${KERNELSOURCE}" == "none" ]] && return 0

	local s9082c_ver="1.1.1"
	local s9082c_url="https://github.com/armbian/s9082c-linux-driver/archive/refs/tags/v${s9082c_ver}.tar.gz"
	if [[ "${GITHUB_MIRROR}" == "ghproxy" ]]; then
		local ghproxy_header="https://ghfast.top/"
		s9082c_url="${ghproxy_header}${s9082c_url}"
	fi

	local target_kver="${IMAGE_INSTALLED_KERNEL_VERSION}-${BRANCH}-${LINUXFAMILY}"
	if [[ -z "${target_kver}" ]]; then
		display_alert "Cannot determine target kernel version" "s9082c DKMS build skipped" "warn"
		return 0
	fi

	display_alert "Installing SmartChip S9082C DKMS Wi-Fi driver" "${EXTENSION}" "info"
	use_clean_environment="yes" chroot_sdcard_apt_get_install "dkms git bc curl"

	use_clean_environment="yes" chroot_sdcard "mkdir -p /usr/src/s9082c-${s9082c_ver}"
	use_clean_environment="yes" chroot_sdcard "curl -fsSL \"${s9082c_url}\" | tar -xz --strip-components=1 -C /usr/src/s9082c-${s9082c_ver}"
	use_clean_environment="yes" chroot_sdcard "dkms add -m s9082c -v ${s9082c_ver} || true"

	declare -ag if_error_find_files_sdcard=("/var/lib/dkms/s9082c*/*/build/*.log")
	use_clean_environment="yes" chroot_sdcard "dkms build -m s9082c -v ${s9082c_ver} -k ${target_kver}"
	use_clean_environment="yes" chroot_sdcard "dkms install -m s9082c -v ${s9082c_ver} --force -k ${target_kver}"

	# Install recommended modprobe options
	use_clean_environment="yes" chroot_sdcard "cp /usr/src/s9082c-${s9082c_ver}/s9082c.conf /etc/modprobe.d/s9082c.conf"
}
