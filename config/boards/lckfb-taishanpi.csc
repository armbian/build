# Rockchip RK3566 quad core 1GB-2GB GBE eMMC USB3 WiFi
BOARD_NAME="TaishanPi 1M"
BOARD_VENDOR="jlclab"
BOARDFAMILY="rk35xx"
BOARD_MAINTAINER="JasonYANG170 gahingwoo"
INTRODUCED="2024"
BOOTCONFIG="lckfb-tspi-rk3566_defconfig"
KERNEL_TARGET="vendor,current,edge"
KERNEL_TEST_TARGET="current"
BOOT_FDT_FILE="rockchip/rk3566-lckfb-tspi.dtb"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
OVERLAY_PREFIX_BOARD="lckfb-tspi-1m"
# screen autodetect probes I2C
PACKAGE_LIST_BOARD="i2c-tools"

# Override family config for this board; let's avoid conditionals in family config.
function post_family_config__tspi_use_radxa_vendor() {
	display_alert "$BOARD" "Mainline U-Boot overrides for $BOARD - $BRANCH" "info"

	BOOTDELAY=1
	BOOTSOURCE="https://github.com/u-boot/u-boot"
	BOOTBRANCH="tag:v2025.04"
	BOOTPATCHDIR="v2025.04"
	BOOTDIR="u-boot-${BOARD}"
	UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin u-boot-rockchip-spi.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd # disable stuff from rockchip64_common; we're using binman here which does all the work already

	# Just use the binman-provided u-boot-rockchip.bin, which is ready-to-go
	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}
}

# Enable the NPU overlay by default on each kernel that has it. The overlay
# comes with the RK356x rocket patches, in the kernel patch directory.
# 900: KERNELPATCHDIR gets its default value in an earlier late_family_config hook.
function late_family_config__900_lckfb_taishanpi_1m_npu_overlay() {
	local patch_dir
	for patch_dir in ${KERNELPATCHDIR}; do
		[[ -f "${SRC}/patch/kernel/${patch_dir}/overlay/${OVERLAY_PREFIX_BOARD}-npu.dtso" ]] || continue
		display_alert "$BOARD" "Enabling the NPU overlay by default" "info"
		declare -g DEFAULT_OVERLAYS="${DEFAULT_OVERLAYS:+${DEFAULT_OVERLAYS} }npu"
		return 0
	done
}

# Board support files (packages/bsp/lckfb-tspi-1m): screen autodetect,
# which probes the touch connector at boot and enables the overlay of the
# attached official MIPI DSI screen.
# Sound: WirePlumber makes the onboard RK809 the default output and input
# (it picked HDMI with no monitor attached), and a udev rule routes the
# RK809 to the speaker connector (the board has no headphone jack).
function post_family_tweaks_bsp__lckfb_taishanpi_1m_board_files() {
	display_alert "$BOARD" "Installing board support files" "info"
	local src="${SRC}/packages/bsp/lckfb-tspi-1m" f mode
	while IFS= read -r -d '' f; do
		mode=644
		[[ -x "${f}" ]] && mode=755
		install -D -m "${mode}" "${f}" "${destination}/${f#"${src}/"}"
	done < <(find "${src}" -path "${src}/phosh" -prune -o -type f -print0)
}

function post_customize_image__lckfb_taishanpi_1m_board_services() {
	chroot_sdcard systemctl --no-reload enable lckfb-tspi-1m-screen.service
	chroot_sdcard systemctl --no-reload enable lckfb-tspi-1m-speaker.service
}

# GNOME images: Phosh, the GNOME-based phone shell, as a second session
# for the 3.1 inch portrait touchscreen, with the squeekboard on-screen
# keyboard. GNOME stays the default; Phosh is picked at the login screen.
# Phosh offers only 100% in Settings > Displays on the 480x800 panel, so
# lckfb-display-scale (packages/bsp/lckfb-tspi-1m/phosh) sets the scale
# in /etc/phosh/phoc.ini instead.
function post_customize_image__lckfb_taishanpi_1m_phosh() {
	[[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == "gnome" ]] || return 0
	display_alert "$BOARD" "Installing Phosh" "info"
	chroot_sdcard_apt_get_install phosh squeekboard gir1.2-gtk-4.0
	local src="${SRC}/packages/bsp/lckfb-tspi-1m/phosh" f mode
	while IFS= read -r -d '' f; do
		mode=644
		[[ -x "${f}" ]] && mode=755
		install -D -m "${mode}" "${f}" "${SDCARD}/${f#"${src}/"}"
	done < <(find "${src}" -type f -print0)
}
