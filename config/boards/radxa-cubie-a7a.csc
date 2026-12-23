# Allwinner A733 (sun60iw2) SBC with GbE, WiFi6/BT, HDMI, PCIe, eMMC/UFS

BOARD_NAME="Cubie A7A"
BOARD_VENDOR="radxa"
BOARDFAMILY="sun60iw2"
BOARD_MAINTAINER="v8wzge"
INTRODUCED="2026"
KERNEL_TARGET="vendor,edge"
KERNEL_TEST_TARGET="vendor"
IMAGE_PARTITION_TABLE="msdos"
HAS_VIDEO_OUTPUT="yes"

BOOTCONFIG_EDGE="radxa_cubie_a7a_defconfig"
BOOT_FDT_FILE="allwinner/sun60i-a733-cubie-a7a.dtb"

# Open-source GPU: the in-tree drm/imagination driver (AW_DRM_POWERVR) uses
# Mesa's PowerVR Vulkan driver plus Zink/KMSRO for GL/GLES. The shared kernel
# also carries pvrsrvkm; this board does not load it.

# WiFi/BT = FCU760K (AIC8800D80 over USB), same wiring as Cubie A7Z.
# sunxi-ve: video codec engine.
MODULES="aic_load_fw_usb aic8800_fdrv_usb aic_btusb_usb sunxi-ve powervr"
PACKAGE_LIST_BOARD="rfkill bluetooth bluez bluez-tools"
# Skip Orange Pi's proprietary GPU userspace; Mesa is installed below.
declare -g SUN60IW2_GPU_USERSPACE="no"

AIC8800_TYPE="usb"
# Pin the release so builds do not depend on the unauthenticated GitHub API.
AIC8800_VERSION="5.0+git20260123.5f7be68d-11"
enable_extension "radxa-aic8800"
# Mesa Teflon delegate (NPU) + TensorFlow/tflite_runtime in the image.
enable_extension "npu-teflon"

# Set A7A_AC101=yes to apply the AC101-codec overlay by default (AC101
# board revisions). AC101B units must leave it unset. The overlay is only
# built for the vendor kernel, so ignore the option on edge.
: "${A7A_AC101:=no}"

# BRANCH is not set yet when this file is sourced (interactive mode asks for
# it later), so select branch options from post_family_config hooks.
function post_family_config__cubie_a7a_vendor_boot() {
	[[ "${BRANCH}" == "vendor" ]] || return 0
	declare -g SRC_EXTLINUX="yes"
	# SRC_EXTLINUX uses SRC_CMDLINE, not SERIALCON; keep serial and display consoles.
	declare -g SRC_CMDLINE="console=ttyS0,115200n8 console=tty1"
}

function post_family_config__cubie_a7a_ac101_overlay() {
	[[ "${A7A_AC101}" == "yes" ]] || return 0
	if [[ "${BRANCH}" == "vendor" ]]; then
		declare -g DEFAULT_OVERLAYS="cubie-a7a-ac101"
	else
		display_alert "A7A_AC101 is vendor-only" "ignoring on BRANCH=${BRANCH}" "warn"
	fi
}

# Radxa ships AC101 or AC101B on the A7A depending on the board revision.
# The base DT describes AC101B; AC101 units add this overlay to extlinux.conf:
#   fdtoverlays /boot/dtb/allwinner/overlay/sun60i-a733-cubie-a7a-ac101.dtbo
# Both codec drivers are built below.

# Boot blobs consumed by the family's uboot_custom_postprocess.
# boot0 extracted from Radxa's u-boot-dlan17 package (u-boot-sunxi-with-spl.bin,
# radxa-cubie-a7s payload used by the unified A733 image); sys_config from
# radxa/allwinner-device branch device-a733-v1.4.8, configs/cubie_a7a.
SUNXI_BOOT0_SDCARD_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/boot0_cubie-a7a.fex"
SUNXI_BOOT0_SPINOR_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/boot0_cubie-a7a.fex"
SUNXI_SYS_CONFIG_FEX="${SRC}/packages/blobs/sunxi/sun60iw2/sys_config_cubie-a7a.fex"

# Radxa's vendor U-Boot (SPL + FIT) is the only payload the A7A SPL can load
# from SD/eMMC/UFS. Fetch the pinned Radxa release deb and extract the unified
# A7S payload. The Orange Pi boot_package format does not boot this board.
RADXA_UBOOT_VERSION="2026.04-6"
RADXA_UBOOT_DEB="u-boot-dlan17_${RADXA_UBOOT_VERSION}_all.deb"
RADXA_UBOOT_DEB_URL="https://github.com/radxa-pkg/u-boot-dlan17/releases/download/${RADXA_UBOOT_VERSION}/${RADXA_UBOOT_DEB}"
RADXA_UBOOT_DEB_SHA256="1160aae20bda9e21c7516681f2be8d9280f61adc4ff3af9c8d4d486a85939d61"
SUNXI_UBOOT_MONOLITHIC="${SRC}/cache/radxa-uboot/${RADXA_UBOOT_VERSION}/u-boot-sunxi-with-spl.bin"
SUNXI_UBOOT_MONOLITHIC_SHA256="88371fe775449126a2a356870639fc34c45653ab3721c75d2e021c0335201c76"

UBOOT_HASH_EXTRA="${RADXA_UBOOT_DEB_SHA256}-$(cat "${SUNXI_BOOT0_SDCARD_FEX}" "${SUNXI_SYS_CONFIG_FEX}" | sha256sum | cut -d' ' -f1)"

function fetch_custom_uboot__cubie_a7a_uboot_payload() {
	[[ "${BRANCH}" == "vendor" ]] || return 0

	local cache_dir="${SRC}/cache/radxa-uboot/${RADXA_UBOOT_VERSION}"
	local deb="${cache_dir}/${RADXA_UBOOT_DEB}"
	local tmp_deb
	mkdir -p "${cache_dir}"

	if [[ -f "${deb}" ]] &&
		! echo "${RADXA_UBOOT_DEB_SHA256}  ${deb}" | sha256sum -c --status; then
		display_alert "Removing cached U-Boot package with a bad checksum" "${deb}" "warn"
		rm -f "${deb}"
	fi
	if [[ ! -f "${deb}" ]]; then
		display_alert "Downloading Radxa U-Boot" "${RADXA_UBOOT_VERSION}" "info"
		tmp_deb="$(mktemp "${deb}.XXXXXX")" ||
			exit_with_error "sun60iw2: cannot create a temporary file next to ${deb}"
		curl --fail --location --retry 3 --retry-all-errors --connect-timeout 15 --max-time 300 \
			--proto '=https' --proto-redir '=https' \
			--output "${tmp_deb}" "${RADXA_UBOOT_DEB_URL}" ||
			{ rm -f "${tmp_deb}"; exit_with_error "sun60iw2: failed to download ${RADXA_UBOOT_DEB_URL}"; }
		echo "${RADXA_UBOOT_DEB_SHA256}  ${tmp_deb}" | sha256sum -c --status ||
			{ rm -f "${tmp_deb}"; exit_with_error "sun60iw2: checksum mismatch for ${RADXA_UBOOT_DEB_URL}"; }
		mv -f "${tmp_deb}" "${deb}" ||
			{ rm -f "${tmp_deb}"; exit_with_error "sun60iw2: cannot install ${deb}"; }
	fi

	if [[ -f "${SUNXI_UBOOT_MONOLITHIC}" ]]; then
		if echo "${SUNXI_UBOOT_MONOLITHIC_SHA256}  ${SUNXI_UBOOT_MONOLITHIC}" | sha256sum -c --status; then
			return 0
		fi
		rm -f "${SUNXI_UBOOT_MONOLITHIC}"
	fi

	local unpack_dir payload tmp_payload
	unpack_dir="$(mktemp -d)"
	run_host_command_logged dpkg-deb -x "${deb}" "${unpack_dir}" ||
		exit_with_error "sun60iw2: failed to unpack ${deb}"
	payload="${unpack_dir}/usr/lib/u-boot/radxa-cubie-a7s/u-boot-sunxi-with-spl.bin"
	[[ -f "${payload}" ]] || exit_with_error "sun60iw2: ${deb} is missing the A7S U-Boot payload"
	echo "${SUNXI_UBOOT_MONOLITHIC_SHA256}  ${payload}" | sha256sum -c --status ||
		exit_with_error "sun60iw2: checksum mismatch for the A7S U-Boot payload"
	tmp_payload="$(mktemp "${SUNXI_UBOOT_MONOLITHIC}.XXXXXX")" ||
		exit_with_error "sun60iw2: cannot create a temporary file next to ${SUNXI_UBOOT_MONOLITHIC}"
	install -m 644 "${payload}" "${tmp_payload}" ||
		{ rm -f "${tmp_payload}"; exit_with_error "sun60iw2: cannot install ${tmp_payload}"; }
	echo "${SUNXI_UBOOT_MONOLITHIC_SHA256}  ${tmp_payload}" | sha256sum -c --status ||
		{ rm -f "${tmp_payload}"; exit_with_error "sun60iw2: checksum mismatch for ${tmp_payload}"; }
	mv -f "${tmp_payload}" "${SUNXI_UBOOT_MONOLITHIC}" ||
		{ rm -f "${tmp_payload}"; exit_with_error "sun60iw2: cannot install ${SUNXI_UBOOT_MONOLITHIC}"; }
	rm -rf "${unpack_dir}"
}

# The family config is sourced after the board config, so a top-level
# write_uboot_platform would be overwritten by the family default. Install
# the A7A layout from a post_family_config hook instead.
function post_family_config__cubie_a7a_uboot_offsets() {
	if [[ "${BRANCH}" == "vendor" ]]; then
		# The A7A SPL loads a FIT U-Boot from boot0 + 0x4a000. Write Radxa's
		# monolithic payload (SPL + FIT) at the boot0 offset of the target's
		# logical sector size: 0x20000 on 512-byte media, 0x102000 on 4K UFS.
		# Writing both offsets would make the 1.4 MiB payloads overlap.
		function write_uboot_platform() {
			local SCRIPT_DIR="$1" DEVICE="$2"
			local payload="${SCRIPT_DIR}/u-boot-monolithic_cubie-a7a.bin"
			if [[ ! -f "${payload}" ]]; then
				{ echo "write_uboot_platform: missing u-boot-monolithic_cubie-a7a.bin" >&2; return 1; }
			fi
			local logical_sector_size seek
			logical_sector_size="$(blockdev --getss "${DEVICE}" 2>/dev/null)" || logical_sector_size=""
			case "${logical_sector_size}" in
				512) seek=256 ;;
				4096) seek=2064 ;;
				*)
					echo "write_uboot_platform: cannot read sector size of ${DEVICE} (got '${logical_sector_size}')" >&2
					return 1
					;;
			esac
			local expected_sector_size="${SECTOR_SIZE:-}"
			if [[ -n "${expected_sector_size}" && "${expected_sector_size}" != "${logical_sector_size}" ]]; then
				echo "write_uboot_platform: ${DEVICE} sector size ${logical_sector_size} does not match requested ${expected_sector_size}" >&2
				return 1
			fi
			local payload_bytes payload_sectors
			payload_bytes="$(stat -c '%s' "${payload}")" ||
				{ echo "write_uboot_platform: cannot read ${payload}" >&2; return 1; }
			payload_sectors=$(( (payload_bytes + 511) / 512 ))

			if [[ "${DPKG_MAINTSCRIPT_NAME:-}" == "postinst" && "${FORCE_UBOOT_UPDATE:-no}" == "yes" && "${DEVICE}" != /dev/loop* ]]; then
				local boot_source boot_disk parent target_start target_end sys_block part_dir part_start part_size
				boot_source="$(findmnt -n -o SOURCE --target /boot 2>/dev/null || true)"
				[[ -n "${boot_source}" ]] || boot_source="$(findmnt -n -o SOURCE --target / 2>/dev/null || true)"
				boot_source="${boot_source%%\[*}"
				boot_disk="${boot_source}"
				while [[ -n "${boot_disk}" ]]; do
					parent="$(lsblk -ndo pkname "${boot_disk}" 2>/dev/null | head -n1 || true)"
					[[ -n "${parent}" ]] || break
					boot_disk="/dev/${parent}"
				done
				if [[ -z "${boot_disk}" || "${boot_disk}" != "${DEVICE}" ]]; then
					echo "write_uboot_platform: refusing to update ${DEVICE}; /boot is on ${boot_disk:-unknown}" >&2
					return 1
				fi
				target_start=$(( seek * 512 ))
				target_end=$(( target_start + payload_bytes ))
				sys_block="/sys/class/block/${DEVICE#/dev/}"
				if [[ -d "${sys_block}" ]]; then
					for part_dir in "${sys_block}"/*/; do
						[[ -r "${part_dir}start" && -r "${part_dir}size" ]] || continue
						part_start="$(cat "${part_dir}start" 2>/dev/null || true)"
						part_size="$(cat "${part_dir}size" 2>/dev/null || true)"
						[[ "${part_start}" =~ ^[0-9]+$ && "${part_size}" =~ ^[0-9]+$ ]] || continue
						if (( part_start * 512 < target_end && (part_start + part_size) * 512 > target_start )); then
							echo "write_uboot_platform: refusing to update ${DEVICE}; U-Boot range overlaps partition ${part_dir%/}" >&2
							return 1
						fi
					done
				fi
			fi

			local backup backup_info device_id
			backup="$(mktemp "${SCRIPT_DIR}/u-boot-backup_cubie-a7a.XXXXXX")" ||
				{ echo "write_uboot_platform: cannot create a backup file in ${SCRIPT_DIR}" >&2; return 1; }
			backup_info="${backup}.info"
			device_id="$(lsblk -ndo MODEL,SERIAL "${DEVICE}" 2>/dev/null | head -n1 | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' || true)"
			if ! dd conv=fsync status=none if="${DEVICE}" of="${backup}" bs=512 skip="${seek}" count="${payload_sectors}" ||
				! printf 'device=%s\ndevice_id=%s\nsector_size=%s\noffset_bytes=%s\nlength_bytes=%s\n' \
					"${DEVICE}" "${device_id}" "${logical_sector_size}" "$(( seek * 512 ))" "${payload_bytes}" > "${backup_info}" ||
				! sync -f "${backup}"; then
				echo "write_uboot_platform: cannot back up the current U-Boot region of ${DEVICE}" >&2
				rm -f "${backup}" "${backup_info}"
				return 1
			fi
			echo "write_uboot_platform: backup of ${DEVICE} saved to ${backup}" >&2
			if dd conv=notrunc,fsync status=none if="${payload}" of="${DEVICE}" bs=512 seek="${seek}" &&
				sync "${DEVICE}"; then
				return 0
			fi
			echo "write_uboot_platform: write failed; restoring the previous U-Boot region from ${backup}" >&2
			if dd conv=notrunc,fsync status=none if="${backup}" of="${DEVICE}" bs=512 seek="${seek}"; then
				sync "${DEVICE}" || true
				echo "write_uboot_platform: previous U-Boot region restored" >&2
			else
				echo "write_uboot_platform: restore failed; backup kept at ${backup}" >&2
			fi
			return 1
		}
	else
		# Mainline U-Boot for the edge branch keeps the family default.
		function write_uboot_platform() {
			local SCRIPT_DIR="$1" DEVICE="$2"
			dd conv=notrunc,fsync status=none if="${SCRIPT_DIR}/u-boot-sunxi-with-spl.bin" of="${DEVICE}" bs=1k seek=8 ||
				{ echo "write_uboot_platform: u-boot write failed" >&2; return 1; }
			sync "${DEVICE}"
		}
	fi
}

# The kernel's parallel dtbs_install target can race while creating the
# vendor subdirectory. Pre-create it to keep the install step deterministic.
function kernel_make_config__cubie_a7a_precreate_dtbs_dirs() {
	[[ -n "${kernel_dest_install_dir:-}" ]] || return 0

	local dts_root="${kernel_work_dir:-${SRC}/cache/sources/${LINUXSOURCEDIR}}/arch/arm64/boot/dts"
	local dest="${kernel_dest_install_dir}/dtbs"
	local d

	mkdir -p "${dest}"
	if [[ -d "${dts_root}" ]]; then
		for d in "${dts_root}"/*/; do
			[[ -d "${d}" ]] || continue
			mkdir -p "${dest}/$(basename "${d}")"
		done
	fi
	mkdir -p "${dest}/allwinner/overlay"
}


# Open-source GPU: the RGX firmware comes from the armbian-firmware package.
# Mesa userspace goes only into non-minimal images; minimal images can
# install it on demand.
function post_family_tweaks__cubie_a7a_mesa_gpu() {
	[[ "${BRANCH}" == "vendor" ]] || return 0

	# The kernel also carries pvrsrvkm. Block it so powervr owns the GPU node.
	mkdir -p "${SDCARD}/etc/modprobe.d"
	echo "blacklist pvrsrvkm" > "${SDCARD}/etc/modprobe.d/blacklist-pvrsrvkm.conf"

	[[ "${BUILD_MINIMAL}" == "yes" ]] && return 0

	mkdir -p "${SDCARD}/etc/environment.d" "${SDCARD}/etc/profile.d"
	printf 'MESA_LOADER_DRIVER_OVERRIDE=zink\nGALLIUM_DRIVER=zink\nPVR_I_WANT_A_BROKEN_VULKAN_DRIVER=1\n' > "${SDCARD}/etc/environment.d/50-powervr-zink.conf"
	# systemd user sessions read environment.d; login shells read profile.d.
	printf 'export MESA_LOADER_DRIVER_OVERRIDE=zink\nexport GALLIUM_DRIVER=zink\nexport PVR_I_WANT_A_BROKEN_VULKAN_DRIVER=1\n' > "${SDCARD}/etc/profile.d/50-powervr-zink.sh"

	# Mesa 25+ (PowerVR Vulkan) is in the backports pocket of the supported
	# Debian and Ubuntu releases; unstable has no backports. Armbian's sources
	# already list it, so add it only when a rewritten source list lost it.
	local apt_suite="${RELEASE}-backports"
	[[ "${RELEASE}" == "sid" ]] && apt_suite="${RELEASE}"
	if ! grep -Rqs "${apt_suite}" "${SDCARD}/etc/apt/sources.list" "${SDCARD}/etc/apt/sources.list.d/" 2>/dev/null; then
		local apt_mirror="${DEBIAN_MIRROR}" apt_components="main"
		local apt_keyring="/usr/share/keyrings/debian-archive-keyring.gpg"
		if [[ "${DISTRIBUTION}" == "Ubuntu" ]]; then
			apt_mirror="${UBUNTU_MIRROR}"
			apt_components="main restricted universe multiverse"
			apt_keyring="/usr/share/keyrings/ubuntu-archive-keyring.gpg"
		fi
		echo "deb [signed-by=${apt_keyring}] http://${apt_mirror} ${apt_suite} ${apt_components}" > "${SDCARD}/etc/apt/sources.list.d/${apt_suite}.list"
	fi
	local packages="mesa-vulkan-drivers libgl1-mesa-dri libglx-mesa0 libegl-mesa0 libgbm1 libvulkan1"
	[[ "${BUILD_DESKTOP}" == "yes" ]] && packages+=" vulkan-tools mesa-utils"
	# A cached rootfs can carry an older libdrm2; -t backports does not pull the
	# release-suite upgrade that the backports Mesa packages depend on.
	local try
	for try in 1 2 3; do
		if chroot_sdcard_apt_get_update && \
			chroot_sdcard_apt_get_install libdrm2 && \
			chroot_sdcard_apt_get_install -t "${apt_suite}" ${packages}; then
			# Older releases can still resolve Mesa < 25; the GPU then falls back
			# to software rendering instead of failing the build.
			if [[ ! -f "${SDCARD}/usr/share/vulkan/icd.d/powervr_mesa_icd.json" ]]; then
				display_alert "Mesa has no PowerVR Vulkan driver" "${RELEASE} Mesa is older than 25; GPU acceleration is unavailable" "warn"
			fi
			return 0
		fi
		display_alert "Mesa install failed, retrying" "attempt ${try}/3 (suite: ${apt_suite})" "warn"
		sleep 5
	done
	exit_with_error "Failed to install Mesa from ${apt_suite}"
}

# Ship the Radxa U-Boot payload inside the u-boot package so package-based
# updates and armbian-install can write bootable media, not only fresh images.
function pre_package_uboot_image__cubie_a7a_install_uboot_payload() {
	[[ "${BRANCH}" == "vendor" ]] || return 0
	run_host_command_logged install -m 644 "${SUNXI_UBOOT_MONOLITHIC}" "${destination}/usr/lib/${uboot_name}/u-boot-monolithic_cubie-a7a.bin"
	postinst_functions+=(cubie_a7a_uboot_postinst)
}

function cubie_a7a_uboot_postinst() {
	[[ "${uboot_write_status:-0}" == 0 ]] || exit "${uboot_write_status}"
}

# The HYM8563 NACKs for the first seconds after power-on, so the initial probe
# fails. Retry the bind until the chip answers.
function post_family_tweaks__cubie_a7a_rtc_bind() {
	[[ "${BRANCH}" == "vendor" ]] || return 0
	cat > "${SDCARD}/etc/systemd/system/hym8563-rtc-bind.service" <<- 'EOD'
		[Unit]
		Description=Bind HYM8563 RTC when its I2C interface is ready

		[Service]
		Type=oneshot
		RemainAfterExit=yes
		ExecStart=/bin/sh -c "for i in $(seq 1 90); do if [ -e /sys/bus/i2c/devices/14-0051/driver ]; then exit 0; fi; echo 14-0051 > /sys/bus/i2c/drivers/rtc-hym8563/bind 2>/dev/null; sleep 2; done; [ -e /sys/bus/i2c/devices/14-0051/driver ] && exit 0; exit 1"
	EOD
	cat > "${SDCARD}/etc/systemd/system/hym8563-rtc-bind.timer" <<- 'EOD'
		[Unit]
		Description=Start the HYM8563 RTC bind retry after boot

		[Timer]
		OnBootSec=10s
		OnUnitInactiveSec=30s
		AccuracySec=1s
		Unit=hym8563-rtc-bind.service

		[Install]
		WantedBy=timers.target
	EOD
	chroot_sdcard systemctl --no-reload enable hym8563-rtc-bind.timer
}
