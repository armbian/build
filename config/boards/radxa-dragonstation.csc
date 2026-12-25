# Qualcomm SC8280XP Snapdragon 8cx Gen 3 octa core up to 32GB RAM NAS UFS NVMe 2x 10GbE WiFi6/BT USB-C
declare -g BOARD_NAME="DragonStation"
declare -g BOARD_VENDOR="radxa"
declare -g BOARD_MAINTAINER=""
declare -g INTRODUCED="2026"
declare -g BOARDFAMILY="sc8280xp"
declare -g KERNEL_TARGET="vendor,edge"
declare -g KERNEL_TEST_TARGET="vendor"

# radxa-edk2-spinor and qcom-fastrpc stay off: Radxa publishes no EDK2 package and no DSP libraries for this board.

declare -g BOOT_FDT_FILE="qcom/sc8280xp-radxa-dragonstation-6.dtb"
declare -g OVERLAY_PREFIX="sc8280xp"

##
## Download sc8280xp firmware from radxa-pkg/radxa-firmware into the BSP package
##
function post_family_tweaks_bsp__radxa_dragonstation_download_firmware() {
	display_alert "Downloading sc8280xp firmware" "${BOARD}: radxa-pkg/radxa-firmware" "info"
	# Pinned to radxa-pkg/radxa-firmware main as of 2026-12-23 so upstream changes cannot break builds
	declare fw_commit="e4b3715d34a0"
	declare fw_base_url="https://raw.githubusercontent.com/radxa-pkg/radxa-firmware/${fw_commit}"
	declare fw_dest="${destination}/lib/firmware"

	run_host_command_logged mkdir -pv "${fw_dest}/qcom/sc8280xp" "${fw_dest}/aeonsemi"

	for fw in qccdsp8280.mbn qcdxkmsuc8280.mbn qcslpi8280.mbn qcvss8280.mbn; do
		run_host_command_logged wget -q --show-progress "${fw_base_url}/radxa-firmware-sc8280xp/lib/firmware/qcom/sc8280xp/${fw}" -O "${fw_dest}/qcom/sc8280xp/${fw}"
	done

	# Aeonsemi AS22xxx 10GbE PHY firmware
	run_host_command_logged wget -q --show-progress "${fw_base_url}/radxa-firmware/lib/firmware/as22x1x_fw_2.4.0.bin" -O "${fw_dest}/aeonsemi/as22x1x_fw.bin"

	# armbian-firmware-full ships the ADSP firmware (qcom/sc8280xp/radxa/dragon-q8b/)
	# and the Iris VPU firmware (qcom/vpu/vpu20_p4_gen2_s6.mbn). Do not add them here.
}

## Include board-specific firmware in the initrd
function post_family_tweaks_bsp__radxa_dragonstation_firmware_in_initrd() {
	display_alert "Adding to bsp-cli" "${BOARD}: board firmware in initrd" "info"
	declare file_added_to_bsp_destination
	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/hooks/dragonstation-firmware" <<- 'FIRMWARE_HOOK'
		#!/bin/bash
		[[ "$1" == "prereqs" ]] && exit 0
		. /usr/share/initramfs-tools/hook-functions
		for f in /lib/firmware/qcom/sc8280xp/*.mbn \
		          /lib/firmware/qcom/sc8280xp/radxa/dragon-q8b/* ; do
			add_firmware "${f#/lib/firmware/}"
		done
		# GPU zap shader (DTS uses the x13s subpath, shipped by armbian-firmware-full)
		add_firmware "qcom/sc8280xp/LENOVO/21BX/qcdxkmsuc8280.mbn"
	FIRMWARE_HOOK
	run_host_command_logged chmod -v +x "${file_added_to_bsp_destination}"
}
