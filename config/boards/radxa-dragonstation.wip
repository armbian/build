# Qualcomm SC8280XP Snapdragon 8cx Gen 3 octa core up to 32GB RAM NAS UFS NVMe 2x 10GbE WiFi6/BT USB-C
declare -g BOARD_NAME="DragonStation"
declare -g BOARD_VENDOR="radxa"
declare -g BOARD_MAINTAINER=""
declare -g INTRODUCED="2026"
declare -g BOARDFAMILY="sc8280xp"
declare -g KERNEL_TARGET="vendor,current,edge"
declare -g KERNEL_TEST_TARGET="current"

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

	# qupv3fw.elf: the I2C bus of the fan controller does not start without it
	for fw in qccdsp8280.mbn qcdxkmsuc8280.mbn qcslpi8280.mbn qcvss8280.mbn qupv3fw.elf; do
		run_host_command_logged curl -fsSL --retry 3 -o "${fw_dest}/qcom/sc8280xp/${fw}" "${fw_base_url}/radxa-firmware-sc8280xp/lib/firmware/qcom/sc8280xp/${fw}"
	done

	# Aeonsemi AS22xxx 10GbE PHY firmware
	run_host_command_logged curl -fsSL --retry 3 -o "${fw_dest}/aeonsemi/as22x1x_fw.bin" "${fw_base_url}/radxa-firmware/lib/firmware/as22x1x_fw_2.4.0.bin"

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
		add_firmware "qcom/sc8280xp/qupv3fw.elf"
		# GPU zap shader (DTS uses the x13s subpath, shipped by armbian-firmware-full)
		add_firmware "qcom/sc8280xp/LENOVO/21BX/qcdxkmsuc8280.mbn"
	FIRMWARE_HOOK
	run_host_command_logged chmod -v +x "${file_added_to_bsp_destination}"
}

## Audio topology for the HDMI and DisplayPort outputs, from the Radxa audioreach-topology package
function post_family_tweaks_bsp__radxa_dragonstation_audio_topology() {
	declare tplg_ver="1.0.4-5"
	declare tplg_sha256="c67a5ed388f953fe9cf1d1922f7fbbe1241edbede24cfcb467e5774d9f41062b"
	declare tplg_deb="firmware-qcom-audioreach_${tplg_ver}_all.deb"
	declare tplg_dir="lib/firmware/qcom/sc8280xp"
	declare tplg_file="SC8280XP-Radxa-DragonStation-6-tplg.bin"
	display_alert "Adding audio topology" "${BOARD}: radxa-pkg/audioreach-topology ${tplg_ver}" "info"

	declare tplg_tmp
	tplg_tmp="$(mktemp -d)"
	run_host_command_logged curl -fsSL --retry 3 -o "${tplg_tmp}/${tplg_deb}" "https://github.com/radxa-pkg/audioreach-topology/releases/download/${tplg_ver}/${tplg_deb}"
	echo "${tplg_sha256}  ${tplg_tmp}/${tplg_deb}" | sha256sum -c - > /dev/null || exit_with_error "${BOARD}: checksum mismatch for ${tplg_deb}"
	run_host_command_logged dpkg-deb -x "${tplg_tmp}/${tplg_deb}" "${tplg_tmp}/x"
	run_host_command_logged mkdir -pv "${destination}/${tplg_dir}/radxa/dragonstation-6"
	run_host_command_logged cp -v "${tplg_tmp}/x/${tplg_dir}/radxa/dragonstation-6/${tplg_file}" "${destination}/${tplg_dir}/radxa/dragonstation-6/"
	run_host_command_logged ln -sfv "radxa/dragonstation-6/${tplg_file}" "${destination}/${tplg_dir}/${tplg_file}"
	run_host_command_logged rm -rf "${tplg_tmp}"
}

function post_family_tweaks__radxa-dragonstation_install_alsa_ucm_conf() {
	# The Radxa backport holds the DragonStation 6 UCM profile. Upstream does not have it.
	declare alsa_ucm_ver="1.2.16.1-radxa-5"
	display_alert "Installing alsa-ucm-conf" "${BOARD}: Radxa ALSA UCM backport ${alsa_ucm_ver}" "info"
	declare alsa_ucm_url="https://github.com/radxa-pkg/alsa-ucm-conf/releases/download/${alsa_ucm_ver}/alsa-ucm-conf_${alsa_ucm_ver}_all.deb"
	declare alsa_ucm_deb="/tmp/alsa-ucm-conf_${alsa_ucm_ver}_all.deb"
	run_host_command_logged curl -fsSL --retry 3 -o "${SDCARD}${alsa_ucm_deb}" "${alsa_ucm_url}"
	chroot_sdcard dpkg -i "${alsa_ucm_deb}"
	run_host_command_logged rm -f "${SDCARD}${alsa_ucm_deb}"
}

## Fan control. The device tree has no cooling maps for the EMC2303 fans.
function post_family_tweaks_bsp__radxa_dragonstation_fan_control() {
	display_alert "Adding to bsp-cli" "${BOARD}: fan control service" "info"
	declare file_added_to_bsp_destination
	add_file_from_stdin_to_bsp_destination "/usr/bin/dragonstation-fan" <<- 'FAN_SCRIPT'
		#!/bin/bash
		# Fan control for the Radxa DragonStation 6 (EMC2303: pwm1 = CPU fan, pwm2/pwm3 = SSD fans).
		# The kernel has no cooling maps for these fans. Without this service the fans stay off.

		MIN=102 MAX=255 # 40 % .. 100 %

		hwmon=""
		find_hwmon() {
			local h
			for h in /sys/class/hwmon/hwmon*; do
				[[ "$(cat "${h}/name" 2> /dev/null)" == "emc2305" ]] && hwmon="${h}" && return 0
			done
			return 1
		}

		set_pwm() { echo "$2" > "${hwmon}/pwm$1" 2> /dev/null; }

		full_speed() { find_hwmon && for n in 1 2 3; do set_pwm "${n}" "${MAX}"; done; }

		# curve <temp m°C> <low m°C> <high m°C>: MIN below low, MAX above high, linear between
		curve() {
			local t=$1 lo=$2 hi=$3
			((t <= lo)) && echo "${MIN}" && return
			((t >= hi)) && echo "${MAX}" && return
			echo $((MIN + (MAX - MIN) * (t - lo) / (hi - lo)))
		}

		# highest temperature (m°C) of the thermal zones whose type matches $1; empty if none is readable
		max_zone() {
			local z t max=""
			for z in /sys/class/thermal/thermal_zone*; do
				[[ "$(cat "${z}/type" 2> /dev/null)" == $1 ]] || continue
				t=$(cat "${z}/temp" 2> /dev/null) || continue
				[[ "${t}" =~ ^[0-9]+$ ]] || continue
				[[ -z "${max}" || "${t}" -gt "${max}" ]] && max="${t}"
			done
			echo "${max}"
		}

		# highest NVMe composite temperature (m°C); "none" without drives, empty if a drive is unreadable
		max_nvme() {
			local h t max="none"
			for h in /sys/class/hwmon/hwmon*; do
				[[ "$(cat "${h}/name" 2> /dev/null)" == "nvme" ]] || continue
				t=$(cat "${h}/temp1_input" 2> /dev/null)
				[[ "${t}" =~ ^[0-9]+$ ]] || { echo ""; return; }
				[[ "${max}" == "none" || "${t}" -gt "${max}" ]] && max="${t}"
			done
			echo "${max}"
		}

		trap 'full_speed; exit 0' TERM INT

		[[ "$1" == "--failsafe" ]] && { full_speed; exit 0; }

		while true; do
			if find_hwmon; then
				cpu=$(max_zone "cpu*-thermal") gpu=$(max_zone "gpuss-*-thermal")
				if [[ -n "${cpu}" && -n "${gpu}" ]]; then
					a=$(curve "${cpu}" 42000 60000) b=$(curve "${gpu}" 35000 55000)
					set_pwm 1 $((a > b ? a : b))
				else
					set_pwm 1 "${MAX}"
				fi
				ssd=$(max_nvme)
				case "${ssd}" in
					none) p="${MIN}" ;;
					"") p="${MAX}" ;;
					*) p=$(curve "${ssd}" 40000 60000) ;;
				esac
				set_pwm 2 "${p}"
				set_pwm 3 "${p}"
			fi
			sleep 2 &
			wait $!
		done
	FAN_SCRIPT
	run_host_command_logged chmod -v +x "${file_added_to_bsp_destination}"

	add_file_from_stdin_to_bsp_destination "/usr/lib/systemd/system/dragonstation-fan.service" <<- 'FAN_UNIT'
		[Unit]
		Description=Radxa DragonStation fan control
		ConditionPathExists=/sys/firmware/devicetree/base/soc@0/geniqup@8c0000/i2c@888000/fan-controller@2c

		[Service]
		Type=simple
		ExecStartPre=-/usr/bin/dragonstation-fan --failsafe
		ExecStart=/usr/bin/dragonstation-fan
		ExecStopPost=-/usr/bin/dragonstation-fan --failsafe
		Restart=always
		RestartSec=1

		[Install]
		WantedBy=multi-user.target
	FAN_UNIT
}

function post_family_tweaks__radxa_dragonstation_enable_fan_control() {
	display_alert "Enabling fan control service" "${BOARD}" "info"
	chroot_sdcard systemctl --no-reload enable dragonstation-fan.service
}
