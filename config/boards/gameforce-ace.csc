# Rockchip RK3588S octa core handheld 6" 1080x1920 touch LCD 12/16GB LPDDR eMMC MicroSD USB-C WiFi/BT HDMI
declare -g BOARD_NAME="GameForce Ace"
declare -g BOARD_VENDOR="gameforce"
declare -g BOARDFAMILY="rockchip64"
declare -g BOARD_MAINTAINER="xdub"
declare -g INTRODUCED="2026"

# Only the mainline 6.18 ("current") branch carries the ACE patches in
# patch/kernel/archive/rockchip64-6.18. The vendor 6.1 kernel has no ACE DTB.
declare -g KERNEL_TARGET="current"
declare -g KERNEL_TEST_TARGET="current"

declare -g FULL_DESKTOP="yes"
declare -g BOOT_LOGO="desktop"
declare -g BOOT_FDT_FILE="rockchip/rk3588s-gameforce-ace.dtb"
declare -g BOOT_SCENARIO="spl-blobs"
declare -g BOOT_SUPPORT_SPI="no"
declare -g IMAGE_PARTITION_TABLE="gpt"
declare -g SERIALCON="ttyS2:1500000" # DTS chosen: serial2 @ 1500000n8

# Must be set at top level: the rockchip64 family derives BOOT_SOC from BOOTCONFIG
# when it is sourced, and only then picks BL31_BLOB / DDR_BLOB. Set in a hook only,
# both blobs stay empty and binman fails with "Is a directory: .../rkbin-tools/".
declare -g BOOTCONFIG="nova-rk3588s_defconfig"
declare -g BOOT_SOC="rk3588"

# Mainline U-Boot. There is no ACE defconfig upstream; REG-Linux boots the ACE
# with the Indiedroid Nova defconfig (same RK3588S, same DDR init), so we do the same.
# If it ever misbehaves, "generic-rk3588_defconfig" is the fallback.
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

# Upstream DTS aliases: mmc0 = &sdhci (eMMC), mmc1 = &sdmmc (SD), mmc2 = &sdio.
# Try the SD card first so a freshly flashed card wins over the Android eMMC.
function pre_config_uboot_target__gameforce_ace_boot_order() {
	declare -a rockchip_uboot_targets=("mmc1" "mmc0" "usb" "pxe" "dhcp")
	display_alert "u-boot for ${BOARD}/${BRANCH}" "boot order '${rockchip_uboot_targets[*]}'" "info"
	sed -i -e "s/#define BOOT_TARGETS.*/#define BOOT_TARGETS \"${rockchip_uboot_targets[*]}\"/" include/configs/rockchip-common.h
	regular_git diff -u include/configs/rockchip-common.h || true
}

# Drivers for ACE hardware that the rockchip64 'current' config leaves off.
function custom_kernel_config__gameforce_ace() {
	opts_m+=(TI_ADS1015)             # analog triggers ADC on I2C4
	opts_m+=(JOYSTICK_GAMEFORCE_ACE) # buttons + sticks + triggers as one gamepad
	opts_m+=(SND_SOC_ES8328_I2C)     # ES8388 analog codec
	opts_m+=(DRM_PANEL_HIMAX_HX8394) # HL055FHAV028C 1080x1920 DSI panel
	opts_m+=(INV_MPU6050_I2C)        # MPU6880 IMU
	opts_m+=(INPUT_PWM_VIBRA)        # rumble motors
	# BQ25703A charger. Built in (=y), not modules: the MFD sub-drivers have no
	# MODULE_ALIAS, so as modules udev never loads them. The VBUS regulator is
	# required by fusb302 (USB-C), which the charger and then the cw2015 battery
	# gauge depend on. Without it: no battery in KDE, no charge status.
	opts_y+=(MFD_BQ257XX)
	opts_y+=(CHARGER_BQ257XX)
	opts_y+=(REGULATOR_BQ257XX)
	opts_y+=(PWRSEQ_SIMPLE)          # SDIO WiFi power sequence
}

# On-screen keyboard for KDE (Wayland). plasma-keyboard is the official Plasma
# virtual keyboard since 6.5 and is in Ubuntu resolute (universe) at 6.6.x.
function post_family_config__gameforce_ace_virtual_keyboard() {
	[[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == kde* ]] || return 0
	display_alert "$BOARD" "adding plasma-keyboard (virtual keyboard)" "info"
	add_packages_to_image plasma-keyboard
}

function post_family_tweaks__gameforce_ace() {
	# Make plasma-keyboard KWin's input method by default (same as
	# System Settings > Keyboard > Virtual Keyboard). Users can still change it.
	if [[ "${BUILD_DESKTOP}" == "yes" && "${DESKTOP_ENVIRONMENT}" == kde* ]]; then
		mkdir -p "${SDCARD}/etc/xdg"
		cat >> "${SDCARD}/etc/xdg/kwinrc" << 'ACE_EOF'
[Wayland]
InputMethod[$e]=/usr/share/applications/org.kde.plasma.keyboard.desktop
VirtualKeyboardEnabled=true
ACE_EOF
	fi
	

	return 0
}
