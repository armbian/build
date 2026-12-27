# @description Enable experimental PanVK for individual applications on the Radxa Cubie A5E.
# SPDX-License-Identifier: GPL-2.0
#
# Set ENABLE_EXTENSIONS=cubie-panvk-v9 and PANVK_V9_SHA256 to the library digest.
# Place a trusted arm64 PanVK build for Valhall v9 and Panfrost DRM in
# userpatches/panvk-v9/libvulkan_panfrost.so. Stock Mesa lacks this backend.
# Run cubie-vulkan vulkaninfo --summary. The tested build supports Wayland and headless use.

function post_family_config__cubie_panvk_v9() {
	if [[ ${BOARD} != radxa-cubie-a5e || ${ARCH} != arm64 || ${RELEASE} != resolute ]]; then
		exit_with_error "Cubie PanVK requires a Radxa Cubie A5E arm64 Resolute image"
	fi
	if [[ ! ${PANVK_V9_SHA256:-} =~ ^[a-f0-9]{64}$ ]]; then
		exit_with_error "Set PANVK_V9_SHA256 to the lowercase SHA-256 digest of the PanVK library"
	fi
	add_packages_to_image libvulkan1 vulkan-tools libdrm2 libwayland-client0 libexpat1 libzstd1 zlib1g libstdc++6
}

function pre_customize_image__cubie_panvk_v9() {
	local lib="${USERPATCHES_PATH}/panvk-v9/libvulkan_panfrost.so"
	local dest="${SDCARD}/opt/cubie-panvk-v9"
	local launcher="${SDCARD}/usr/local/bin/cubie-vulkan"
	if [[ ! -f ${lib} || -e ${dest} || -e ${launcher} ]]; then
		exit_with_error "Check the PanVK input library and remove conflicting image files"
	fi
	install -D -m 0644 "${lib}" "${dest}/libvulkan_panfrost.so"
	printf '%s  %s\n' "${PANVK_V9_SHA256}" "${dest}/libvulkan_panfrost.so" | sha256sum --check --status ||
		exit_with_error "PanVK library checksum mismatch"

	cat > "${dest}/panvk.json" <<-'JSON'
	{
	    "file_format_version": "1.0.0",
	    "ICD": {
	        "library_path": "./libvulkan_panfrost.so",
	        "api_version": "1.3.0"
	    }
	}
	JSON

	mkdir -p "${SDCARD}/usr/local/bin"
	cat > "${launcher}" <<-'SH'
	#!/bin/sh
	set -eu
	if [ "$#" -eq 0 ] || [ "$(id -u)" -eq 0 ]; then
		echo 'Run cubie-vulkan PROGRAM [ARGS...] as a regular user.' >&2
		exit 1
	fi
	export VK_DRIVER_FILES=/opt/cubie-panvk-v9/panvk.json
	unset VK_ICD_FILENAMES VK_ADD_DRIVER_FILES
	export PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1
	exec "$@"
	SH
	chmod 0755 "${launcher}"
}
