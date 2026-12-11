# Rockchip RK3588S octa core handheld 6" 1080x1920 touch LCD 12/16GB LPDDR eMMC MicroSD USB-C WiFi/BT HDMI
declare -g BOARD_NAME="Ace"
declare -g BOARD_VENDOR="gameforce"
declare -g BOARDFAMILY="rockchip64"
declare -g BOARD_MAINTAINER="xdub"
declare -g INTRODUCED="2026"

declare -g KERNEL_TARGET="edge"
declare -g KERNEL_TEST_TARGET="edge"

declare -g FULL_DESKTOP="yes"
declare -g BOOT_LOGO="desktop"
declare -g BOOT_FDT_FILE="rockchip/rk3588s-gameforce-ace.dtb"
declare -g BOOT_SCENARIO="spl-blobs"
declare -g BOOT_SUPPORT_SPI="no"
declare -g IMAGE_PARTITION_TABLE="gpt"
declare -g SERIALCON="ttyS2:1500000" # DTS chosen: serial2 @ 1500000n8

declare -g BOOTCONFIG="nova-rk3588s_defconfig"
declare -g BOOT_SOC="rk3588"

function post_family_config__gameforce_ace_use_mainline_uboot() {
	display_alert "$BOARD" "mainline U-Boot v2026.10 (nova-rk3588s) for $BOARD / $BRANCH" "info"

	declare -g BOOTCONFIG="nova-rk3588s_defconfig"
	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" seek=64 conv=notrunc status=none
	}
}

function pre_config_uboot_target__gameforce_ace_boot_order() {
	declare -a rockchip_uboot_targets=("mmc1" "mmc0" "usb" "pxe" "dhcp")
	display_alert "u-boot for ${BOARD}/${BRANCH}" "boot order '${rockchip_uboot_targets[*]}'" "info"
	sed -i -e "s/#define BOOT_TARGETS.*/#define BOOT_TARGETS \"${rockchip_uboot_targets[*]}\"/" include/configs/rockchip-common.h
	regular_git diff -u include/configs/rockchip-common.h || true
}

function post_family_config__gameforce_ace_virtual_keyboard() {
	[[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == kde* ]] || return 0
	local vkbd_pkg="plasma-keyboard"
	case "${RELEASE}" in
		bookworm|trixie|noble) vkbd_pkg="maliit-keyboard" ;;
	esac
	display_alert "$BOARD" "adding ${vkbd_pkg} (virtual keyboard)" "info"
	add_packages_to_image "${vkbd_pkg}"
}

function post_family_tweaks_bsp__gameforce_ace() {
	display_alert "$BOARD" "adding board specific BSP files to deb" "info"
	cp -rv "${SRC}/packages/bsp/${BOARD}/"* "${destination}/"
	return 0
}

function post_family_tweaks__gameforce_ace() {
	# Make plasma-keyboard KWin's input method by default (same as
	# System Settings > Keyboard > Virtual Keyboard). Users can still change it.
	if [[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == kde* ]]; then
		local vkbd_desktop=""
		if [[ -f "${SDCARD}/usr/share/applications/org.kde.plasma.keyboard.desktop" ]]; then
			vkbd_desktop="/usr/share/applications/org.kde.plasma.keyboard.desktop"
		elif [[ -f "${SDCARD}/usr/share/applications/com.github.maliit.keyboard.desktop" ]]; then
			vkbd_desktop="/usr/share/applications/com.github.maliit.keyboard.desktop"
		fi
		if [[ -n "${vkbd_desktop}" ]]; then
			mkdir -p "${SDCARD}/etc/xdg"
			cat <<- ACE_EOF >> "${SDCARD}/etc/xdg/kwinrc"
				[Wayland]
				InputMethod[\$e]=${vkbd_desktop}
			ACE_EOF
		fi
	fi
	
	return 0
}
