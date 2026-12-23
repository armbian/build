# @description Makes an Asahi installer OS package from the image: `${version}.asahi.zip` (`esp/` and `root.img`) and `${version}.asahi.json` (installer data). Install from macOS with the Asahi installer bootstrap and `INSTALLER_DATA`/`REPO_BASE` that point to these files.
# SPDX-License-Identifier: GPL-2.0-only
#
# Package format: https://github.com/AsahiLinux/asahi-installer (src/osinstall.py)
# Install from macOS, with the JSON at $REPO_BASE/installer_data.json and the zip in $REPO_BASE/os/:
#   curl -sL https://alx.sh > /tmp/alx.sh   # bootstrap; then set INSTALLER_DATA and REPO_BASE in it
# The image needs the ESP as partition 1 and the root filesystem as partition 2 (grub extension layout).

# The package needs partition 1 ESP and partition 2 root. A separate /boot moves root to partition 3.
function extension_finish_config__asahi_installer_layout() {
	[[ -z "${BOOTFS_TYPE}" && "${BOOTPART_REQUIRED}" != "yes" ]] ||
		exit_with_error "Asahi installer package needs no separate /boot" "BOOTFS_TYPE=${BOOTFS_TYPE} BOOTPART_REQUIRED=${BOOTPART_REQUIRED}"
	# asahi_extract_partition counts in 512-byte sectors.
	[[ "${SECTOR_SIZE:-512}" == "512" ]] || exit_with_error "Asahi installer package needs 512-byte sectors" "SECTOR_SIZE=${SECTOR_SIZE}"
	# The installer reads the zip and the JSON as they are.
	declare -g SKIP_COMPRESSING="${SKIP_COMPRESSING:+${SKIP_COMPRESSING},}zip,json"
}

function add_host_dependencies__asahi_installer_deps() {
	EXTRA_BUILD_DEPS+=("fs-tools::mtools")
}

# Cut partition <number> out of <image> into <file>. No loop device: they are unreliable in containers.
function asahi_extract_partition() {
	declare image="${1}" number="${2}" file="${3}" start size
	read -r start size < <(sfdisk -J "${image}" | python3 -c "import json,sys; p=json.load(sys.stdin)['partitiontable']['partitions'][${number}-1]; print(p['start'], p['size'])")
	[[ -n "${size}" ]] || exit_with_error "Cannot find partition ${number}" "${image}"
	# Sector size 512. 1 MiB blocks are exact only for MiB-aligned partitions.
	((start % 2048 == 0 && size % 2048 == 0)) || exit_with_error "Partition ${number} is not MiB-aligned" "${image}"
	run_host_command_logged dd if="${image}" of="${file}" bs=1M skip=$((start / 2048)) count=$((size / 2048)) status=none
}

function post_build_image__900_asahi_installer_package() {
	declare image="${DESTIMG}/${version}.img"
	declare package_dir="${DESTIMG}/${version}.asahi"
	declare zip_file="${DESTIMG}/${version}.asahi.zip"
	declare json_file="${DESTIMG}/${version}.asahi.json"
	declare esp_image="${DESTIMG}/${version}.asahi-esp.tmp"
	declare esp_uuid esp_size root_size
	declare os_name="Armbian ${REVISION} ${RELEASE^}"
	[[ "${BUILD_DESKTOP}" == "yes" ]] && os_name+=" ${DESKTOP_ENVIRONMENT^}"

	display_alert "Making Asahi installer package" "${version}" "info"
	run_host_command_logged rm -rf "${package_dir}"
	run_host_command_logged mkdir -p "${package_dir}/esp"

	[[ $(sfdisk -J "${image}" | python3 -c "import json,sys; print(len(json.load(sys.stdin)['partitiontable']['partitions']))") == 2 ]] ||
		exit_with_error "Asahi installer package needs exactly 2 partitions" "${image}"
	asahi_extract_partition "${image}" 1 "${esp_image}"
	# The installer copies root.img raw. Its size must be a multiple of 4 KiB; partitions are MiB-aligned.
	asahi_extract_partition "${image}" 2 "${package_dir}/root.img"

	esp_uuid=$(blkid -s UUID -o value "${esp_image}")
	esp_size=$(stat -c %s "${esp_image}")
	root_size=$(stat -c %s "${package_dir}/root.img")
	run_host_command_logged mcopy -s -p -i "${esp_image}" "::/*" "${package_dir}/esp/"
	run_host_command_logged rm -f "${esp_image}"

	[[ -n "${esp_uuid}" && -s "${package_dir}/esp/m1n1/boot.bin" ]] || exit_with_error "ESP has no m1n1/boot.bin" "${image}"
	((root_size % 4096 == 0)) || exit_with_error "root.img size is not a multiple of 4 KiB" "${root_size}"

	(cd "${package_dir}" && run_host_command_logged zip -r -q "${zip_file}" esp root.img) || exit_with_error "Cannot make the Asahi zip" "${zip_file}"
	run_host_command_logged rm -rf "${package_dir}"

	# volume_id: the installer formats a new ESP. The same FAT serial keeps the /boot/efi fstab entry valid.
	# supported_fw: macOS versions for the boot stub, the same as the Fedora Asahi Remix list.
	cat <<- INSTALLER_DATA > "${json_file}"
		{
		  "os_list": [
		    {
		      "name": "${os_name}",
		      "default_os_name": "Armbian",
		      "boot_object": "m1n1.bin",
		      "next_object": "m1n1/boot.bin",
		      "package": "${version}.asahi.zip",
		      "supported_fw": ["12.3", "12.3.1", "13.5", "14.8.3"],
		      "partitions": [
		        {
		          "name": "EFI",
		          "type": "EFI",
		          "size": "${esp_size}B",
		          "format": "fat",
		          "volume_id": "0x${esp_uuid//-/}",
		          "copy_firmware": true,
		          "copy_installer_data": true,
		          "source": "esp"
		        },
		        {
		          "name": "Root",
		          "type": "Linux",
		          "size": "${root_size}B",
		          "expand": true,
		          "image": "root.img"
		        }
		      ]
		    }
		  ]
		}
	INSTALLER_DATA
	python3 -m json.tool "${json_file}" > /dev/null || exit_with_error "Asahi installer data is not valid JSON" "${json_file}"

	display_alert "Asahi installer package" "$(basename "${zip_file}") $(du -h "${zip_file}" | cut -f1)" "info"
}
