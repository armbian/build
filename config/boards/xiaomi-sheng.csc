# Qualcomm SM8550P (8 cores), 8/12/16 GiB LPDDR5X, UFS 4.0, 12.4" 3K 144 Hz,
# Wi-Fi 7 (WCN7850) + BT 5.3. Mainline Linux port; boots via the stock ABL
# (Android boot images), no U-Boot involved.
#
# Board assets live in packages/bsp/xiaomi-sheng/ (ALSA UCM, WirePlumber DSP
# config, UCM init, MiPPS charger auth, touch daemon, ABL kernel postinst).
# This file only wires them into the image and sets the per-board facts.

declare -g BOARD_NAME="Pad 6S Pro 12.4"
declare -g BOARD_VENDOR="xiaomi"
declare -g BOARD_MAINTAINER="xindaowei0"
declare -g INTRODUCED="2024"
declare -g BOARDFAMILY="sm8550-sheng"
declare -g KERNEL_TARGET="current"
declare -g KERNEL_TEST_TARGET="current"
declare -g EXTRAWIFI="no"
declare -g HAS_VIDEO_OUTPUT="yes"
declare -g BOOTCONFIG="none"
declare -g IMAGE_PARTITION_TABLE="gpt"
declare -g -a ABL_DTB_LIST=("sm8550-xiaomi-sheng")
declare -g BOOTIMG_CMDLINE_EXTRA="udmabuf.size_limit_mb=256 quiet loglevel=3"
# Full firmware set: qcom/sm8550/sheng BDF, ath12k WCN7850, qca (Bluetooth),
# cirrus speaker amps, novatek touch panel, nanosic (keyboard MCU).
declare -g BOARD_FIRMWARE_INSTALL="-full"

function xiaomi-sheng_is_userspace_supported() {
	[[ "${RELEASE}" == "trixie" ]] && return 0
	[[ "${RELEASE}" == "noble" ]] && return 0
	return 1
}

function xiaomi-sheng_is_userspace_supported_alert() {
	if ! xiaomi-sheng_is_userspace_supported; then
		[[ -n "${RELEASE}" ]] && display_alert "Missing userspace for ${BOARD}" \
			"${RELEASE} does not have the userspace needed by ${BOARD}" "warn"
		return 1
	fi
	return 0
}

# ---------------------------------------------------------------------------
# Files shipped in the armbian-bsp-cli package
# ---------------------------------------------------------------------------
function post_family_tweaks_bsp__xiaomi-sheng_assets() {
	xiaomi-sheng_is_userspace_supported_alert || return 0

	# ALSA UCM: six speaker amps behind the WCD9385 + CS35L43 codec complex.
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/Xiaomi-Pad6SPro.conf \
		$destination/usr/share/alsa/ucm2/Xiaomi/sheng/Xiaomi-Pad6SPro.conf
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/HiFi.conf \
		$destination/usr/share/alsa/ucm2/Xiaomi/sheng/HiFi.conf
	mkdir -p $destination/usr/share/alsa/ucm2/conf.d/sm8550
	ln -sfv ../../Xiaomi/sheng/Xiaomi-Pad6SPro.conf \
		$destination/usr/share/alsa/ucm2/conf.d/sm8550/Xiaomi-Pad6SPro.conf
	install -Dm755 $SRC/packages/bsp/xiaomi-sheng/sheng-ucm-init.sh \
		$destination/usr/local/bin/sheng-ucm-init.sh
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/sheng-ucm-init.service \
		$destination/usr/lib/systemd/system/sheng-ucm-init.service

	# WirePlumber: keep the ALSA DSP card from being replaced by a Dummy sink.
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/90-alsa-dsp.conf \
		$destination/etc/wireplumber/wireplumber.conf.d/90-alsa-dsp.conf
	if [[ "${RELEASE}" == "noble" ]]; then
		# Noble ships WirePlumber 0.4, which reads Lua rules, not the .conf format.
		install -Dm644 $SRC/packages/bsp/xiaomi-sheng/90-alsa-dsp.lua \
			$destination/etc/wireplumber/main.lua.d/90-alsa-dsp.lua
	fi

	# Nanosic WN8030 keyboard MCU firmware (hid-nanosic-wn8030 requests it).
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/firmware/nanosic/MCU_Upgrade.bin \
		$destination/usr/lib/firmware/nanosic/MCU_Upgrade.bin
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/etc/modules-load.d/sheng-keyboard.conf \
		$destination/etc/modules-load.d/sheng-keyboard.conf

	# Wi-Fi: probe ath12k_wifi7 only after persist is mounted, so the original
	# MAC (persist:/kiwi_v2/wlan_mac.bin) is in place before the firmware load.
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/etc/modprobe.d/sheng-wlan.conf \
		$destination/etc/modprobe.d/sheng-wlan.conf
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/usr/lib/systemd/system/sheng-wlan.service \
		$destination/usr/lib/systemd/system/sheng-wlan.service

	# Bring-up diagnostics: dump the boot facts to /boot/sheng-diag.txt so a
	# failed boot can be read from TWRP instead of typing commands on device.
	install -Dm755 $SRC/packages/bsp/xiaomi-sheng/usr/local/bin/sheng-diag.sh \
		$destination/usr/local/bin/sheng-diag.sh
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/usr/lib/systemd/system/sheng-diag.service \
		$destination/usr/lib/systemd/system/sheng-diag.service

	# Update the ABL boot image from the kernel postinst (no extra tooling).
	install -Dm655 $SRC/packages/bsp/xiaomi-sheng/zz-update-abl-kernel \
		$destination/etc/kernel/postinst.d/zz-update-abl-kernel

	# Camera bring-up helper (mainline qcom-camss: media-ctl link/format setup).
	install -Dm755 $SRC/packages/bsp/xiaomi-sheng/usr/local/bin/sheng-camera.sh \
		$destination/usr/local/bin/sheng-camera

	# Keep kernel messages off the console.
	install -Dm644 $SRC/packages/bsp/xiaomi-sheng/etc/sysctl.d/99-sheng-quiet.conf \
		$destination/etc/sysctl.d/99-sheng-quiet.conf
	return 0
}

# ---------------------------------------------------------------------------
# initramfs needs: early display/DRM, touch, keyboard and RF firmware
# ---------------------------------------------------------------------------
function post_family_tweaks_bsp__xiaomi-sheng_initrd() {
	declare file_added_to_bsp_destination
	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/hooks/xiaomi-sheng-firmware" <<- 'FIRMWARE_HOOK'
		#!/bin/bash
		[[ "$1" == "prereqs" ]] && exit 0
		. /usr/share/initramfs-tools/hook-functions
		# device BDFs and firmware that must be in initrd for early KMS/DRM,
		# touch, keyboard, Wi-Fi and Bluetooth
		for dir in qcom/sm8550/sheng ath12k/WCN7850 qca cirrus novatek nanosic; do
			[ -d "/lib/firmware/$dir" ] || continue
			for f in $(find "/lib/firmware/$dir" -type f); do
				add_firmware "${f#/lib/firmware/}"
			done
		done
		for f in qcom/sm8550/Xiaomi-Pad6SPro-tplg.bin qcom/a740_sqe.fw qcom/gmu_gen70200.bin; do
			if [ -f "/lib/firmware/$f" ]; then
				add_firmware "$f" || exit 1
			fi
		done
		exit 0
	FIRMWARE_HOOK
	chmod +x "${file_added_to_bsp_destination}"

	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/modules" <<- 'EXTRA_MODULES'
		spi-geni-qcom
		nt36532e_ts
		hid_nanosic_wn8030
	EXTRA_MODULES
}

# ---------------------------------------------------------------------------
# Device packages from the port's debian-sheng tree + firmware overlay
# ---------------------------------------------------------------------------
function post_family_tweaks__xiaomi-sheng_local_packages() {
	xiaomi-sheng_is_userspace_supported_alert || return 0

	# ALSA UCM and Qualcomm sensor configuration, packaged exactly as
	# debian-sheng ships them (dpkg-deb --build on the vendored trees).
	local pkg deb deb_dir
	deb_dir="$(mktemp -d "${TMPDIR:-/tmp}/armbian-${BOARD}-localdebs.XXXXXX")"
	for pkg in sheng-sensors-files; do
		[[ -d "${SRC}/packages/bsp/xiaomi-sheng/localdebs/${pkg}" ]] || continue
		deb="${deb_dir}/armbian-${pkg}.deb"
		display_alert "$BOARD" "Building local package ${pkg}" "info"
		run_host_command_logged dpkg-deb --build --root-owner-group \
			"${SRC}/packages/bsp/xiaomi-sheng/localdebs/${pkg}" "${deb}"
		install_deb_chroot "${deb}"
	done
	rm -rf "${deb_dir}"

	# Full device firmware set from the port's own firmware repo. Overlaid on
	# /lib/firmware instead of using a package with Conflicts: linux-firmware,
	# so the Armbian base firmware stays intact.
	display_alert "$BOARD" "Overlaying device firmware from sheng-firmware" "info"
	local fw_dir="${SRC}/cache/sources/sheng-firmware"
	# fetch_from_repo exits the build shell on failure, so run it in a subshell.
	if ! ( fetch_from_repo "https://github.com/Xiaomi-sheng-armbian/sheng-firmware" "sheng-firmware" "branch:master" ); then
		display_alert "$BOARD" "sheng-firmware fetch failed, checking the cached checkout" "warn"
	fi
	# Accept only a usable cached checkout: a valid commit and the firmware payload.
	if ! git -C "${fw_dir}" rev-parse --verify -q HEAD >/dev/null 2>&1 \
		|| [[ ! -d "${fw_dir}/ath12k" || ! -d "${fw_dir}/qcom" ]]; then
		display_alert "$BOARD" "no usable sheng-firmware checkout (fetch and cache both failed)" "err"
		return 1
	fi
	mkdir -p "${SDCARD}/usr/lib/firmware"
	run_host_command_logged cp -a "${fw_dir}/." "${SDCARD}/usr/lib/firmware/"
	# Do not ship the Git database with the firmware payload.
	rm -rf "${SDCARD}/usr/lib/firmware/.git"
	return 0
}

# ---------------------------------------------------------------------------
# The initrd cache key is computed from /etc/initramfs-tools, so add a digest
# of the early firmware files (added to the ramdisk by the initramfs hook).
# A firmware change then invalidates the cached initrd.
# ---------------------------------------------------------------------------
function pre_update_initramfs__xiaomi-sheng_firmware_digest() {
	local dir f
	local digest_file="${MOUNT}/etc/initramfs-tools/sheng-early-firmware.sha256"
	local -a checksum_files=()
	[[ -d "${MOUNT}/etc/initramfs-tools" ]] || return 0
	for dir in qcom/sm8550/sheng ath12k/WCN7850 qca cirrus novatek nanosic; do
		[[ -d "${MOUNT}/lib/firmware/${dir}" ]] || continue
		mapfile -t -O "${#checksum_files[@]}" checksum_files \
			< <(find "${MOUNT}/lib/firmware/${dir}" -type f | LC_ALL=C sort)
	done
	for f in qcom/sm8550/Xiaomi-Pad6SPro-tplg.bin qcom/a740_sqe.fw qcom/gmu_gen70200.bin; do
		[[ -f "${MOUNT}/lib/firmware/${f}" ]] && checksum_files+=("${MOUNT}/lib/firmware/${f}")
	done
	{
		if [[ ${#checksum_files[@]} -gt 0 ]]; then
			sha256sum "${checksum_files[@]}" | sed "s|${MOUNT}||g"
		fi
	} > "${digest_file}"
	return 0
}

# ---------------------------------------------------------------------------
# persist mount: appended after Armbian rebuilt /etc/fstab (create_fs wipes it
# during image assembly), otherwise the stock persist partition -- and the
# original WLAN MAC inside it -- is never mounted.
# ---------------------------------------------------------------------------
function pre_umount_final_image__xiaomi-sheng_persist_fstab() {
	# The rootfs is already rsynced to MOUNT at this point; SDCARD is the source.
	local fstab="${MOUNT}/etc/fstab"
	[[ -f "${fstab}" ]] || return 0
	if ! grep -q "PARTLABEL=persist" "${fstab}"; then
		echo "PARTLABEL=persist /mnt/sheng-persist ext4 ro,noload,nosuid,nodev,noexec,nofail,x-systemd.device-timeout=10s 0 0" \
			>> "${fstab}"
		display_alert "$BOARD" "Added persist mount to /etc/fstab" "info"
	fi
	return 0
}

# ---------------------------------------------------------------------------
# Rootfs: userspace daemons, persist mount, services
# ---------------------------------------------------------------------------
function post_family_tweaks__xiaomi-sheng_rootfs() {
	xiaomi-sheng_is_userspace_supported_alert || return 0

	# All packages below are in Debian trixie main. Do not enable the Armbian
	# repo during the rootfs build: apt.armbian.com is not needed and can be
	# unreachable (502), which fails the build. unudhcpd is Armbian-only and
	# only serves USB-gadget networking; this board does not use it.
	do_with_retries 3 chroot_sdcard_apt_get_update
	# mkbootimg is needed by the zz-update-abl-kernel postinst hook.
	do_with_retries 3 chroot_sdcard_apt_get_install \
		alsa-ucm-conf qbootctl qrtr-tools dropbear-bin rfkill mkbootimg v4l-utils \
		libqt6dbus6 libqt6network6 libqt6svg6 libqt6widgets6
	# Debian mkbootimg imports python gki, which is not packaged. The import
	# only serves GKI signing, not ABL boot images.
	chroot_sdcard "sed -i -E 's|^from gki\.|# &|' /usr/bin/mkbootimg"

	# Touch: Qualcomm SSC userspace (libssc) + NT36532E touch host processor.
	install_deb_chroot "${SRC}/packages/bsp/xiaomi-sheng/libssc_0.4.2-1_arm64.deb"
	install_deb_chroot "${SRC}/packages/bsp/xiaomi-sheng/xiaomi-sheng-thp_0.3.9_arm64.deb"
	install_deb_chroot "${SRC}/packages/bsp/xiaomi-sheng/xiaomi-pen-status_0.2.3+trixie1_arm64.deb"

	mkdir -p "${SDCARD}/mnt/sheng-persist" "${SDCARD}/usr/lib/firmware/ath12k/WCN7850/hw2.0"
	ln -fs /mnt/sheng-persist/kiwi_v2/wlan_mac.bin \
		"${SDCARD}/usr/lib/firmware/ath12k/WCN7850/hw2.0/wlan_mac.bin"

	chroot_sdcard systemctl enable qbootctl.service
	chroot_sdcard systemctl enable sheng-ucm-init.service
	chroot_sdcard systemctl enable sheng-wlan.service
	chroot_sdcard systemctl enable sheng-diag.service
	return 0
}
