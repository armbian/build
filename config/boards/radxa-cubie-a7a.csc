# Allwinner A733 (sun60iw2) SBC with GbE, WiFi6/BT, HDMI, PCIe, eMMC/UFS

BOARD_NAME="Cubie A7A"
BOARD_VENDOR="radxa"
BOARDFAMILY="sun60iw2"
BOARD_MAINTAINER="v8wzge"
INTRODUCED="2026"
KERNEL_TARGET="vendor,edge"
KERNEL_TEST_TARGET="vendor"
IMAGE_PARTITION_TABLE="msdos"
HAS_VIDEO_OUTPUT="no" # no desktop image; HDMI console/DRM still comes up

BOOTCONFIG_EDGE="radxa_cubie_a7a_defconfig"
BOOT_FDT_FILE="allwinner/sun60i-a733-cubie-a7a.dtb"

# GPU stack selection. "mesa" (default) uses the in-tree drm/imagination
# driver (AW_DRM_POWERVR) with Mesa's PowerVR Vulkan driver plus Zink/KMSRO
# for GL/GLES. "proprietary" uses Orange Pi's pvrsrvkm userspace.
# Override with: A7A_GPU_STACK=proprietary ./compile.sh ...
# The vendor kernel always carries both modules; MODULES selects the one to
# load and /etc/modprobe.d blacklists the other.
: "${A7A_GPU_STACK:=mesa}"

# WiFi/BT = FCU760K (AIC8800D80 over USB), same wiring as Cubie A7Z.
# sunxi-ve: video codec engine. pvrsrvkm/powervr depends on A7A_GPU_STACK.
MODULES="aic_load_fw_usb aic8800_fdrv_usb aic_btusb_usb sunxi-ve"
PACKAGE_LIST_BOARD="rfkill bluetooth bluez bluez-tools"
if [[ "${A7A_GPU_STACK}" == "proprietary" ]]; then
	MODULES+=" pvrsrvkm"
else
	MODULES+=" powervr"
	# Skip Orange Pi's proprietary GPU userspace; Mesa is installed below.
	declare -g SUN60IW2_GPU_USERSPACE="no"
fi

AIC8800_TYPE="usb"
# Pin the release so builds do not depend on the unauthenticated GitHub API.
AIC8800_VERSION="5.0+git20260123.5f7be68d-11"
enable_extension "radxa-aic8800"

SRC_EXTLINUX="yes"
# SRC_EXTLINUX uses SRC_CMDLINE, not SERIALCON; keep serial and display consoles.
SRC_CMDLINE="console=ttyS0,115200n8 console=tty1"

# Set A7A_AC101=yes to apply the AC101-codec overlay by default (AC101
# board revisions). AC101B units must leave it unset. The overlay is only
# built for the vendor kernel, so ignore the option on edge.
: "${A7A_AC101:=no}"

# BRANCH is not set yet when this file is sourced (interactive mode asks for
# it later), so select the overlay from a post_family_config hook.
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

# Radxa's vendor U-Boot (SPL + FIT), the only payload the A7A SPL can load
# from SD/eMMC/UFS. The Armbian/Orange Pi boot_package is a different container
# format and is not bootable from media on this board.
SUNXI_UBOOT_MONOLITHIC="${SRC}/packages/blobs/sunxi/sun60iw2/u-boot-monolithic_cubie-a7a.bin"

UBOOT_HASH_EXTRA="$(cat "${SUNXI_BOOT0_SDCARD_FEX}" "${SUNXI_SYS_CONFIG_FEX}" "${SUNXI_UBOOT_MONOLITHIC}" | sha256sum | cut -d' ' -f1)"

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
			dd conv=notrunc,fsync status=none if="${payload}" of="${DEVICE}" bs=512 seek="${seek}" ||
				{ echo "write_uboot_platform: monolithic write at sector ${seek} failed" >&2; return 1; }
			sync "${DEVICE}"
			return 0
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
	[[ "${A7A_GPU_STACK}" == "proprietary" ]] && return 0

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
		if [[ "${DISTRIBUTION}" == "Ubuntu" ]]; then
			apt_mirror="${UBUNTU_MIRROR}"
			apt_components="main restricted universe multiverse"
		fi
		echo "deb http://${apt_mirror} ${apt_suite} ${apt_components}" > "${SDCARD}/etc/apt/sources.list.d/${apt_suite}.list"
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
