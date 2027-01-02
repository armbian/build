# Qualcomm QCS9075 octa core 36GB LPDDR5 SoC UFS NVMe 2x 2.5GbE HDMI
declare -g BOARD_NAME="AIRbox Q900"
declare -g BOARD_VENDOR="radxa"
declare -g BOARD_MAINTAINER="HeyMeco"
declare -g INTRODUCED="2025"
declare -g BOARDFAMILY="sa8775p"
declare -g KERNEL_TARGET="current"
declare -g KERNEL_TEST_TARGET="current"
declare -g BOOT_FDT_FILE="qcom/qcs9075-radxa-airbox-q900.dtb"
declare -g BOARD_FIRMWARE_INSTALL="-full" # GPU, VPU and DSP firmware
enable_extension "qcom-fastrpc"
declare -g QDL_FIRMWARE_DIR="Lemans/radxa-airbox-q900" # for the image-output-qdl-ufs extension

function post_family_config__radxa_airbox_q900_uboot() {
	declare -g BOOTCONFIG="qcom_radxa_airbox_q900_defconfig"
	declare -g BOOTSOURCE="${MAINLINE_UBOOT_SOURCE}"
	declare -g BOOTBRANCH="tag:v2027.01-rc5" # First version that signs the image for this SoC
	declare -g BOOTPATCHDIR="v2027.01"
	declare -g UBOOT_TARGET_MAP="all;;u-boot.mbn"
	declare -g ATFSOURCE="none"
}

function add_host_dependencies__radxa_airbox_q900_uboot() {
	declare -g EXTRA_BUILD_DEPS="${EXTRA_BUILD_DEPS} python3-cryptography" # signs u-boot.mbn
}

# U-Boot replaces the UEFI firmware in the "uefi" partition. Never write it automatically.
function write_uboot_platform() {
	echo "Flash u-boot.mbn to the uefi partition in EDL mode."
}

function post_family_tweaks_bsp__radxa_airbox_q900_firmware_in_initrd() {
	display_alert "Adding to bsp-cli" "${BOARD}: firmware in initrd" "info"
	declare file_added_to_bsp_destination # will be filled in by add_file_from_stdin_to_bsp_destination
	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/hooks/radxa-airbox-q900-firmware" <<- 'FIRMWARE_HOOK'
		#!/bin/bash
		[[ "$1" == "prereqs" ]] && exit 0
		. /usr/share/initramfs-tools/hook-functions
		add_firmware "qcom/sa8775p/a663_zap.mbn" # gpu
		add_firmware "qcom/a660_sqe.fw"          # gpu
		add_firmware "qcom/a663_gmu.bin"         # gpu gmu
		add_firmware "qcom/sa8775p/qupv3fw.elf"  # i2c/spi/uart serial engines
		# The DSP firmware is only on the root filesystem and the driver does not retry: load it from there
		find "${DESTDIR}" -name "qcom_q6v5_pas.ko*" -delete
	FIRMWARE_HOOK
	run_host_command_logged chmod -v +x "${file_added_to_bsp_destination}"
}

# HDMI audio: the LEMANS-EVK topology already routes MultiMedia4 (PCM 3) to DP0
function post_family_tweaks_bsp__radxa_airbox_q900_hdmi_audio() {
	display_alert "Adding to bsp-cli" "${BOARD}: HDMI audio" "info"
	declare card="LEMANS-Radxa-AIRbox-Q900" # sound card name in the device tree
	declare ucm="/usr/share/alsa/ucm2"

	run_host_command_logged mkdir -p "${destination}/usr/lib/firmware/qcom/sa8775p" "${destination}${ucm}/conf.d/sa8775p"
	run_host_command_logged ln -sf "LEMANS-EVK-tplg.bin" "${destination}/usr/lib/firmware/qcom/sa8775p/${card}-tplg.bin"
	run_host_command_logged ln -sf "../../Qualcomm/sa8775p/${card}.conf" "${destination}${ucm}/conf.d/sa8775p/${card}.conf"

	add_file_from_stdin_to_bsp_destination "${ucm}/Qualcomm/sa8775p/${card}.conf" <<- 'UCM_CARD'
		Syntax 4

		SectionUseCase."HiFi" {
			File "/Qualcomm/sa8775p/LEMANS-Radxa-AIRbox-Q900-HiFi.conf"
			Comment "HiFi quality music"
		}
	UCM_CARD

	add_file_from_stdin_to_bsp_destination "${ucm}/Qualcomm/sa8775p/${card}-HiFi.conf" <<- 'UCM_HIFI'
		SectionVerb {
			EnableSequence [
				cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia4' 1"
			]

			DisableSequence [
				cset "name='DISPLAY_PORT_RX_0 Audio Mixer MultiMedia4' 0"
			]

			Value {
				TQ "HiFi"
			}
		}

		SectionDevice."HDMI" {
			Comment "HDMI playback"

			Value {
				PlaybackPriority 200
				PlaybackPCM "hw:${CardId},3"
				PlaybackChannels 2
				JackControl "DP0 Jack"
			}
		}
	UCM_HIFI
}
