# Rockchip RK3588 octa core, dual GbE, eMMC, microSD, USB3 and two HDMI outputs
BOARD_NAME="TaishanPi 4M"
BOARD_VENDOR="jlclab"
BOARDFAMILY="rockchip-rk3588"
BOARD_MAINTAINER="gahingwoo"
INTRODUCED="2026"
BOOTCONFIG="lckfb-tspi-4m-rk3588_defconfig"
KERNEL_TARGET="vendor,edge"
KERNEL_TEST_TARGET="vendor"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3588-lckfb-tspi-4m.dtb"
SERIALCON="ttyS2"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
OVERLAY_PREFIX_BOARD="lckfb-tspi-4m"
# The onboard HYM8563 supplies the system clock at boot.
PACKAGE_LIST_BOARD_REMOVE="fake-hwclock"
# screen autodetect probes I2C; an EC20 4G module in the mini PCIe slot
# needs ModemManager
PACKAGE_LIST_BOARD="i2c-tools modemmanager alsa-ucm-conf"

# Mainline U-Boot for both branches (vendor and edge); the board is not in
# the vendor U-Boot.
function post_family_config__lckfb_taishanpi_4m_use_mainline_uboot() {
	display_alert "$BOARD" "Using mainline U-Boot for $BOARD / $BRANCH" "info"

	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin"

	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}
}

# Board support files (packages/bsp/lckfb-tspi-4m), for both kernels:
# - screen autodetect: probes the touch controllers of the two MIPI DSI
#   connectors at boot and enables the overlay of the attached official
#   screen (the overlays have the same names on vendor and edge)
# - ES8388 UCM profiles, one per kernel since the codec drivers differ, and
#   WirePlumber names/priorities for the sound devices
# - EC20 4G module: call audio over USB audio, linked to the speaker and
#   microphone only while a call is active
# - NetworkManager: ignore p2p0, the duplicate Wi-Fi interface of the vendor
#   kernel
# - lckfb-touch-calibrate: touchscreen calibration for the DSI screens, with
#   a desktop entry; writes a libinput calibration udev rule through pkexec
# - environment.d: GDK_DISABLE=vulkan, since GTK 4 aborts on the Mali Vulkan
#   driver when it shows camera or video frames
function post_family_tweaks_bsp__lckfb_taishanpi_4m_board_files() {
	display_alert "$BOARD" "Installing board support files" "info"
	local src="${SRC}/packages/bsp/lckfb-tspi-4m" f mode
	while IFS= read -r -d '' f; do
		mode=644
		[[ -x "${f}" ]] && mode=755
		install -D -m "${mode}" "${f}" "${destination}/${f#"${src}/"}"
	done < <(find "${src}" -type f -print0)
}

function post_customize_image__lckfb_taishanpi_4m_board_services() {
	chroot_sdcard systemctl --no-reload enable lckfb-tspi-4m-screen.service
	chroot_sdcard systemctl --global enable lckfb-tspi-4m-call-audio.service
	# Desktop images: a font with Chinese, Japanese and Korean glyphs, for
	# web pages, file names and the text messages of the 4G module
	[[ "${BUILD_DESKTOP}" == "yes" ]] && chroot_sdcard_apt_get_install fonts-noto-cjk
	# Desktop images: what lckfb-touch-calibrate needs to draw its targets
	# (GTK 4 with cairo) and to save the calibration (pkexec)
	[[ "${BUILD_DESKTOP}" == "yes" ]] && chroot_sdcard_apt_get_install python3-gi python3-gi-cairo gir1.2-gtk-4.0 pkexec
	# GNOME images: a dialer and an SMS app for the 4G module, and a camera
	# app on the vendor kernel, where the MIPI cameras work
	if [[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == "gnome" ]]; then
		local apps=(gnome-calls callaudiod chatty)
		# Bookworm has no gnome-snapshot
		[[ "${BRANCH}" == vendor* && "${RELEASE}" != bookworm ]] && apps+=(gnome-snapshot)
		chroot_sdcard_apt_get_install "${apps[@]}"
	fi
}

# MIPI cameras on the vendor kernel: the Rockchip 3A server for picture
# quality, and rk-pw-camera so desktop apps (GNOME Snapshot, browsers) can
# use the ISP, whose multi-planar API PipeWire does not support. Both come
# from the Armbian repository, so this runs once that repository is
# enabled; skip quietly if a package is not there yet.
function post_armbian_repo_customize_image__lckfb_taishanpi_4m_camera() {
	[[ "${BRANCH}" == vendor* ]] || return 0
	local pkgs=(camera-engine-rkaiq-rk3588)
	[[ "${BUILD_DESKTOP}" == "yes" ]] && pkgs+=(rk-pw-camera)
	local pkg available=()
	for pkg in "${pkgs[@]}"; do
		if chroot_sdcard apt-cache show "${pkg}" > /dev/null 2>&1; then
			available+=("${pkg}")
		else
			display_alert "$BOARD" "Camera package ${pkg} is not in the repository, skipping" "wrn"
		fi
	done
	((${#available[@]})) || return 0
	display_alert "$BOARD" "Installing camera support: ${available[*]}" "info"
	chroot_sdcard_apt_get_install "${available[@]}"
}
