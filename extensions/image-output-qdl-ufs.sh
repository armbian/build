#!/usr/bin/env bash
# @description Converts the Armbian image into a QDL-flashable `.tar` archive with the complete boot firmware, for Qualcomm boards that boot from UFS. LUN 0 gets the system, the other LUNs get the firmware from `QDL_FIRMWARE_DIR` of the `armbian/qcombin` repo. The archive replaces the raw image. U-Boot replaces the vendor UEFI. Requires `sfdisk` >= 2.41 (util-linux). Do not combine it with the `ufs` extension.

declare -g QDL_UFS_LOOP=""
declare -g QDL_UFS_MOUNT=""

function extension_prepare_config__image_output_qdl_ufs() {
	declare -g SECTOR_SIZE=4096
}

function extension_finish_config__image_output_qdl_ufs() {
	[[ -n "${QDL_FIRMWARE_DIR}" ]] || exit_with_error "QDL_FIRMWARE_DIR is not set" "${EXTENSION}: ${BOARD}"
	# The Imager writes an image named "-ufs" to LUN 0 as is.
	[[ "${EXTRA_IMAGE_SUFFIX}" != *-ufs* ]] || exit_with_error "Do not combine this extension with 'ufs'" "${EXTENSION}"
}

function post_build_image__900_convert_to_qdl_ufs() {
	[[ -z $version ]] && exit_with_error "version is not set"

	display_alert "Fetching qcombin" "${BOARD}" "info"
	fetch_from_repo "${QCOMBIN_SOURCE:-https://github.com/armbian/qcombin}" "qcombin" "${QCOMBIN_BRANCH:-branch:main}"
	declare firmware="${SRC}/cache/sources/qcombin/${QDL_FIRMWARE_DIR}"
	[[ -f "${firmware}/rawprogram4.xml" ]] || exit_with_error "No QDL firmware in qcombin" "${QDL_FIRMWARE_DIR}"

	display_alert "Creating QDL flash archive" "${version}" "info"
	declare img="${DESTIMG}/${version}.img"
	declare outdir="${DESTIMG}/${BOARD}" flash="${DESTIMG}/${BOARD}/flash"
	rm -rf "${outdir}"
	mkdir -p "${flash}"
	run_host_command_logged cp -r "${firmware}/." "${flash}/"

	# "name start size" of each partition, in sectors of 4096 bytes
	declare -a parts=()
	mapfile -t parts < <(sfdisk --sector-size 4096 -J "${img}" | python3 -c "import sys,json; [print(p['name'], p['start'], p['size']) for p in json.load(sys.stdin)['partitiontable']['partitions']]")
	[[ " ${parts[*]}" == *" rootfs "* ]] || exit_with_error "No rootfs partition in the image" "${parts[*]}"
	declare part name start size
	declare -a files=()
	declare -i gpt_backup=$(($(stat -c %s "${img}") / 4096 - 5))

	run_host_command_logged dd if="${img}" of="${flash}/gpt_main0.bin" bs=4096 count=6 status=none
	run_host_command_logged dd if="${img}" of="${flash}/gpt_backup0.bin" bs=4096 skip="${gpt_backup}" status=none
	for part in "${parts[@]}"; do
		read -r name start size <<< "${part}"
		run_host_command_logged dd if="${img}" of="${outdir}/${name}.img" bs=4096 skip="${start}" count="${size}" conv=sparse status=none
		files+=("${BOARD}/${name}.img")
	done

	{
		echo '<?xml version="1.0" ?>'
		echo '<data>'
		qdl_ufs_program PrimaryGPT gpt_main0.bin 0 6
		for part in "${parts[@]}"; do
			read -r name start size <<< "${part}"
			qdl_ufs_program "${name}" "../${name}.img" "${start}" "${size}"
		done
		qdl_ufs_program BackupGPT gpt_backup0.bin "${gpt_backup}" 5
		echo '</data>'
	} > "${flash}/rawprogram0.xml"

	qdl_ufs_use_uboot "${outdir}/rootfs.img" "${flash}"

	rm "${img}"
	display_alert "Creating archive" "${version}.tar" "info"
	# The XML files and the programmer come first: the Imager looks for them to recognize the archive.
	run_host_command_logged tar --remove-files -cf "${DESTIMG}/${version}.tar" -C "${DESTIMG}" "${BOARD}/flash" "${files[@]}"
	rm -rf "${outdir}"
	return 0
}

# <label> <file> <start sector> <sectors>
function qdl_ufs_program() {
	printf '  <program SECTOR_SIZE_IN_BYTES="4096" file_sector_offset="0" filename="%s" label="%s" num_partition_sectors="%s" physical_partition_number="0" readbackverify="false" sparse="false" start_sector="%s"/>\n' "$2" "$1" "$4" "$3"
}

# Put the U-Boot of the image in both slots of the uefi partition. <rootfs image> <flash dir>
function qdl_ufs_use_uboot() {
	QDL_UFS_MOUNT="${DESTIMG}/rootfs_mount"
	mkdir -p "${QDL_UFS_MOUNT}"
	QDL_UFS_LOOP=$(losetup -r -f --show "$1")
	add_cleanup_handler "image_output_qdl_ufs_cleanup"
	run_host_command_logged mount -o ro,noload "${QDL_UFS_LOOP}" "${QDL_UFS_MOUNT}"
	run_host_command_logged cp "${QDL_UFS_MOUNT}/usr/lib/linux-u-boot-${BRANCH}-${BOARD}/u-boot.mbn" "$2/"
	execute_and_remove_cleanup_handler "image_output_qdl_ufs_cleanup"

	declare -i sectors=$((($(stat -c %s "$2/u-boot.mbn") + 4095) / 4096)) room
	while read -r room; do
		((sectors <= room)) || exit_with_error "U-Boot does not fit in the uefi partition" "${sectors} of ${room} sectors"
	done < <(grep 'filename="uefi.elf"' "$2/rawprogram4.xml" | sed -n 's/.*num_partition_sectors="\([0-9]*\)".*/\1/p')
	sed -i 's/filename="uefi.elf"/filename="u-boot.mbn"/' "$2/rawprogram4.xml"
	[[ "$(grep -c 'filename="u-boot.mbn"' "$2/rawprogram4.xml")" -eq 2 ]] || exit_with_error "Expected two uefi partitions" "${QDL_FIRMWARE_DIR}/rawprogram4.xml"
	rm "$2/uefi.elf"
}

function image_output_qdl_ufs_cleanup() {
	if [[ -n "${QDL_UFS_LOOP}" ]]; then
		umount "${QDL_UFS_MOUNT}" 2> /dev/null
		losetup -d "${QDL_UFS_LOOP}" 2> /dev/null
		QDL_UFS_LOOP=""
	fi
	rm -rf --one-file-system "${QDL_UFS_MOUNT}"
}
