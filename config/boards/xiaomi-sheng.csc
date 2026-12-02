# Xiaomi Pad 6S Pro 12.4 — Qualcomm SM8550P (sheng), 12.4" 3K tablet,
# 8/12/16 GiB RAM, UFS. Mainline Linux port; boots via the stock ABL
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
declare -g KERNEL_TARGET="current,edge"
declare -g KERNEL_TEST_TARGET="current"
declare -g EXTRAWIFI="no"
declare -g BOOTCONFIG="none"
declare -g IMAGE_PARTITION_TABLE="gpt"
declare -g -a ABL_DTB_LIST=("sm8550-xiaomi-sheng")
declare -g BOOTIMG_CMDLINE_EXTRA="udmabuf.size_limit_mb=256 quiet"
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

	# Xiaomi MiPPS/PPS charger authentication (needs the edge kernel).
	if [[ "$BRANCH" == "edge" ]]; then
		install -Dm755 $SRC/packages/bsp/xiaomi-sheng/xiaomi-mipps-auth \
			$destination/usr/libexec/xiaomi-mipps-auth
		install -Dm644 $SRC/packages/bsp/xiaomi-sheng/xiaomi-mipps-auth.service \
			$destination/usr/lib/systemd/system/xiaomi-mipps-auth.service
		install -Dm644 $SRC/packages/bsp/xiaomi-sheng/90-xiaomi-mipps-auth.rules \
			$destination/usr/lib/udev/rules.d/90-xiaomi-mipps-auth.rules
	fi

	# Update the ABL boot image from the kernel postinst (no extra tooling).
	install -Dm655 $SRC/packages/bsp/xiaomi-sheng/zz-update-abl-kernel \
		$destination/etc/kernel/postinst.d/zz-update-abl-kernel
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
			[ -f "/lib/firmware/$f" ] && add_firmware "$f"
		done
	FIRMWARE_HOOK
	chmod +x "${file_added_to_bsp_destination}"

	add_file_from_stdin_to_bsp_destination "/etc/initramfs-tools/modules" <<- 'EXTRA_MODULES'
		spi-geni-qcom
		nt36532e_ts
		hid_nanosic_wn8030
	EXTRA_MODULES
}

# ---------------------------------------------------------------------------
# Rootfs: userspace daemons, persist mount, services
# ---------------------------------------------------------------------------
function post_family_tweaks__xiaomi-sheng_rootfs() {
	xiaomi-sheng_is_userspace_supported_alert || return 0

	mv "${SDCARD}"/etc/apt/sources.list.d/armbian.sources.disabled \
		"${SDCARD}"/etc/apt/sources.list.d/armbian.sources
	do_with_retries 3 chroot_sdcard_apt_get_update
	do_with_retries 3 chroot_sdcard_apt_get_install \
		alsa-ucm-conf qbootctl qrtr-tools unudhcpd dropbear-bin

	# Touch: Qualcomm SSC userspace (libssc) + NT36532E touch host processor.
	install_deb_chroot "${SRC}/packages/bsp/xiaomi-sheng/libssc_0.4.2-1_arm64.deb"
	install_deb_chroot "${SRC}/packages/bsp/xiaomi-sheng/xiaomi-sheng-thp_0.3.9_arm64.deb"

	mv "${SDCARD}"/etc/apt/sources.list.d/armbian.sources \
		"${SDCARD}"/etc/apt/sources.list.d/armbian.sources.disabled
	do_with_retries 3 chroot_sdcard_apt_get_update

	# persist (stock Android partition, read-only) holds the WLAN MAC.
	if ! grep -q "PARTLABEL=persist" "${SDCARD}/etc/fstab"; then
		echo "PARTLABEL=persist /mnt/sheng-persist ext4 ro,noload,nosuid,nodev,noexec,nofail,x-systemd.device-timeout=10s 0 0" \
			>> "${SDCARD}/etc/fstab"
	fi
	mkdir -p "${SDCARD}/mnt/sheng-persist" "${SDCARD}/usr/lib/firmware/ath12k/WCN7850/hw2.0"
	ln -fs /mnt/sheng-persist/kiwi_v2/wlan_mac.bin \
		"${SDCARD}/usr/lib/firmware/ath12k/WCN7850/hw2.0/wlan_mac.bin"

	chroot_sdcard systemctl enable qbootctl.service
	chroot_sdcard systemctl enable sheng-ucm-init.service
	chroot_sdcard systemctl enable sheng-wlan.service
	[[ "$BRANCH" == "edge" ]] && chroot_sdcard systemctl enable xiaomi-mipps-auth.service
	return 0
}

# ---------------------------------------------------------------------------
# Kernel .config: generated from the kernel tree itself
#   arch/arm64/configs/sm8550.config is a Kconfig fragment, so merge it on top
#   of the arm64 defconfig instead of keeping a duplicated snapshot in Armbian.
# ---------------------------------------------------------------------------
function custom_kernel_config__xiaomi-sheng_in_tree_config() {
	[[ -f .config ]] || return 0
	display_alert "$BOARD" "Kernel config: arch/arm64/configs/sm8550.config (fragment)" "info"
	run_kernel_make defconfig
	run_host_command_logged bash scripts/kconfig/merge_config.sh -m .config arch/arm64/configs/sm8550.config
	run_kernel_make olddefconfig
	if declare -p kernel_config_modifying_hashes >/dev/null 2>&1; then
		kernel_config_modifying_hashes+=("in-tree-config-fragment-sm8550")
	fi
	return 0
}
