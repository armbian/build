# Allwinner A733 (sun60iw2) octa-core, 2-16GB LPDDR5, GbE, PCIe 3.0,
# USB 3.1, WiFi6/BT (USB AIC8800), HDMI, microSD, eMMC/UFS combo slot.
#
# The vendor branch is the primary target: it is the only branch with the
# Allwinner UFS host driver (CONFIG_AW_UFS) needed by the onboard UFS module.
# The edge target is kept for mainline testing; it has no UFS support.
# The board ships with Radxa U-Boot in SPI NOR, which boots via
# /boot/extlinux/extlinux.conf; SRC_EXTLINUX makes the image bootable with
# both that bootloader and Armbian's own U-Boot.
#
# UFS image (opt-in): add ENABLE_EXTENSIONS=ufs to the build command to get a
# 4096-byte-sector image for the eMMC/UFS combo slot. It cannot be written to
# an SD card, so it is not built by default.
BOARD_NAME="Cubie A7A"
BOARD_VENDOR="radxa"
BOARDFAMILY="sun60iw2"
BOARD_MAINTAINER="v8wzge"
INTRODUCED="2026"
KERNEL_TARGET="vendor edge"
KERNEL_TEST_TARGET="vendor edge"
IMAGE_PARTITION_TABLE="msdos"
HAS_VIDEO_OUTPUT="no" # no desktop image; HDMI console/DRM still comes up

BOOTCONFIG_EDGE="radxa_cubie_a7a_defconfig"
BOOT_FDT_FILE="allwinner/sun60i-a733-cubie-a7a.dtb"

# GPU stack selection. "mesa" (default) uses the in-tree drm/imagination
# driver (AW_DRM_POWERVR) with Mesa's PowerVR Vulkan driver plus Zink/KMSRO
# for GL/GLES. "proprietary" uses Orange Pi's pvrsrvkm userspace.
# Override with: A7A_GPU_STACK=proprietary ./compile.sh ...
: "${A7A_GPU_STACK:=mesa}"

# WiFi/BT = FCU760K (AIC8800D80 over USB), same wiring as Cubie A7Z.
# sunxi-ve: video codec engine. pvrsrvkm/powervr depends on A7A_GPU_STACK.
MODULES="aic_load_fw_usb aic8800_fdrv_usb aic_btusb_usb sunxi-ve"
PACKAGE_LIST_BOARD="rfkill bluetooth bluez bluez-tools"
if [[ "${A7A_GPU_STACK}" == "proprietary" ]]; then
	MODULES+=" pvrsrvkm"
else
	MODULES+=" powervr"
	# Skip Orange Pi's proprietary GPU userspace and module; Mesa is installed below.
	declare -g SUN60IW2_GPU_USERSPACE="no"
	declare -g SUN60IW2_GPU_MODULE="no"
	PACKAGE_LIST_BOARD+=" mesa-vulkan-drivers libgl1-mesa-dri libglx-mesa0 libegl-mesa0 libgbm1 libvulkan1 vulkan-tools mesa-utils"
fi

AIC8800_TYPE="usb"
# Pin the release so builds do not depend on the unauthenticated GitHub API.
AIC8800_VERSION="5.0+git20260123.5f7be68d-11"
enable_extension "radxa-aic8800"

SRC_EXTLINUX="yes"

# Set A7A_AC101=yes to apply the AC101-codec overlay by default (AC101
# board revisions). AC101B units must leave it unset.
: "${A7A_AC101:=no}"
if [[ "${A7A_AC101}" == "yes" ]]; then
	DEFAULT_OVERLAYS="cubie-a7a-ac101"
fi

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

UBOOT_HASH_EXTRA="$(cat "${SUNXI_BOOT0_SDCARD_FEX}" "${SUNXI_SYS_CONFIG_FEX}" | sha256sum | cut -d' ' -f1)"

# The family config is sourced after the board config, so a top-level
# write_uboot_platform would be overwritten by the family default. Install
# the A7A layout from a post_family_config hook instead.
function post_family_config__cubie_a7a_uboot_offsets() {
	if [[ "${BRANCH}" == "vendor" ]]; then
		# The A7A SPL loads a FIT U-Boot from boot0 + 0x4a000. Write Radxa's
		# monolithic payload (SPL + FIT) at both the 512-byte and 4K-sector
		# boot0 offsets, which makes one image valid for SD, eMMC and UFS.
		function write_uboot_platform() {
			local SCRIPT_DIR="$1" DEVICE="$2"
			local payload=""
			if [[ -f "${SCRIPT_DIR}/u-boot-monolithic_cubie-a7a.bin" ]]; then
				payload="${SCRIPT_DIR}/u-boot-monolithic_cubie-a7a.bin"
			elif [[ -n "${SUNXI_UBOOT_MONOLITHIC:-}" && -f "${SUNXI_UBOOT_MONOLITHIC}" ]]; then
				payload="${SUNXI_UBOOT_MONOLITHIC}"
			fi
			if [[ -n "${payload}" ]]; then
				local seek
				for seek in 256 2064; do
					dd conv=notrunc,fsync status=none if="${payload}" of="${DEVICE}" bs=512 seek="${seek}" ||
						{ echo "write_uboot_platform: monolithic write at sector ${seek} failed" >&2; return 1; }
				done
				sync "${DEVICE}"
				return 0
			fi
			{ echo "write_uboot_platform: missing u-boot-monolithic_cubie-a7a.bin" >&2; return 1; }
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

# The shared vendor config is console/minimal oriented. Enable the on-SoC
# blocks the Cubie A7A exposes but other sun60iw2 boards never needed.
function custom_kernel_config__cubie_a7a_enable_hardware() {
	[[ -f .config ]] || return 0

	# Audio: AC101B base codec; AC101 is enabled for the overlay variant.
	kernel_config_set_y SND_SOC_AC101B

	# NPU in-tree.
	kernel_config_set_y AW_NNA_VIP
	kernel_config_set_y NNA_VIP2

	# CPU DVFS, thermal sensor, PM domains and the arisc mailbox stack.
	kernel_config_set_y AW_CPUFREQ_DT
	kernel_config_set_y AW_THERMAL
	kernel_config_set_y AW_PM_DOMAINS
	kernel_config_set_y AW_MSGBOX
	kernel_config_set_y AW_HWSPINLOCK

	# PCIe 3.0 x1, PWM (fan and 40-pin), GPADC and efuse/SID.
	kernel_config_set_y AW_PCIE_RC
	kernel_config_set_y AW_PWM
	kernel_config_set_y AW_GPADC
	kernel_config_set_y AW_SID

	# SPI NOR boot flash access and the crypto engine.
	kernel_config_set_m SPIF_SUNXI
	kernel_config_set_y AW_SPI_NG_ATOMIC_XFER
	kernel_config_set_y CRYPTO_DEV_ALLWINNER

	# HDMI output (DE/TCON/HDMI) on top of the DRM display core.
	kernel_config_set_y AW_DRM_DE
	kernel_config_set_y AW_DRM_TCON
	kernel_config_set_y AW_DRM_TCON_TOP
	kernel_config_set_y AW_DRM_TCON_TV
	kernel_config_set_y AW_DRM_HDMI_TX
	kernel_config_set_y AW_DRM_HDMI20

	if [[ "${A7A_GPU_STACK}" != "proprietary" ]]; then
		# In-tree Imagination PowerVR driver (module "powervr").
		kernel_config_set_m AW_DRM_POWERVR
	fi
}

# Open-source GPU userspace: RGX firmware (not in linux-firmware), Zink env,
# and the latest Mesa from trixie-backports.
function post_family_tweaks__cubie_a7a_mesa_gpu() {
	[[ "${BRANCH}" == "vendor" ]] || return 0
	[[ "${A7A_GPU_STACK}" == "proprietary" ]] && return 0

	local fw_dir="${SDCARD}/usr/lib/firmware/powervr"
	mkdir -p "${fw_dir}" "${SDCARD}/etc/modprobe.d" "${SDCARD}/etc/environment.d"
	run_host_command_logged cp -v "${SRC}/packages/blobs/firmware/powervr/rogue_36.56.104.183_v1.fw" "${fw_dir}/"
	printf 'MESA_LOADER_DRIVER_OVERRIDE=zink\nGALLIUM_DRIVER=zink\nPVR_I_WANT_A_BROKEN_VULKAN_DRIVER=1\n' > "${SDCARD}/etc/environment.d/50-powervr-zink.conf"

	if ! grep -Rqs "trixie-backports" "${SDCARD}/etc/apt/sources.list" "${SDCARD}/etc/apt/sources.list.d/" 2>/dev/null; then
		echo "deb http://deb.debian.org/debian trixie-backports main" > "${SDCARD}/etc/apt/sources.list.d/trixie-backports.list"
	fi
	local try
	for try in 1 2 3; do
		chroot_sdcard "apt-get update" && \
			chroot_sdcard "DEBIAN_FRONTEND=noninteractive apt-get install -y --fix-missing -t trixie-backports mesa-vulkan-drivers libgl1-mesa-dri libglx-mesa0 libegl-mesa0 libgbm1 libvulkan1 vulkan-tools mesa-utils" && return 0
		display_alert "Mesa install failed, retrying" "attempt ${try}/3" "warn"
		sleep 5
	done
	exit_with_error "Failed to install Mesa from trixie-backports"
}

# Ship the Radxa U-Boot payload inside the installed u-boot package dir so
# armbian-install can also write bootable media, not just the image.
function pre_umount_final_image__cubie_a7a_install_uboot_payload() {
	[[ "${BRANCH}" == "vendor" ]] || return 0
	local dir
	for dir in "${MOUNT}"/usr/lib/linux-u-boot-*radxa-cubie-a7a*; do
		[[ -d "${dir}" ]] || continue
		run_host_command_logged cp -v "${SUNXI_UBOOT_MONOLITHIC}" "${dir}/u-boot-monolithic_cubie-a7a.bin"
	done
}
