# Rockchip RK3588 SoC octa core 4-16GB SoC 2x1GBe eMMC USB3 NVMe SATA WiFi/BT HDMI DP HDMI-In RS232 RS485 LCD RotaryEncoder
declare -g BOARD_NAME="R58X-Pro"
declare -g BOARD_VENDOR="mekotronics"
declare -g BOARDFAMILY="rockchip-rk3588"
declare -g BOARD_MAINTAINER=""
declare -g INTRODUCED="2024"
declare -g KERNEL_TARGET="edge,vendor"
declare -g BOOT_FDT_FILE="rockchip/rk3588-mekotronics-r58x-pro.dtb" # mainline name; see below for vendor
declare -g DISPLAY_MANAGER="wayland"
declare -g ASOUND_STATE="asound.state.rk3588hd"
declare -g BOOT_SOC="rk3588"
declare -g IMAGE_PARTITION_TABLE="gpt"
# Does not have a UEFI_EDK2_BOARD_ID

enable_extension "uboot-mainline-mmc-env-storage" # store u-boot env in mmc (boot0/boot1)

if [[ "${BRANCH}" == vendor* ]]; then
	# Attention: does _not_ use the vendor/mekotronics shared config anymore; mainline u-boot also for vendor kernel.

	display_alert "$BOARD" "vendor configuration applied for $BOARD / $BRANCH" "info"
	declare -g BOOT_FDT_FILE="rockchip/rk3588-blueberry-edge-v12-maizhuo-linux.dtb" # different for vendor

	# For the bluetooth
	declare -g BLUETOOTH_HCIATTACH_PARAMS="-s 115200 /dev/ttyS6 bcm43xx 1500000" # For the bluetooth-hciattach extension
	enable_extension "bluetooth-hciattach"                                       # Enable the bluetooth-hciattach extension

	# For the u-boot-menu extension (build with 'EXT=u-boot-menu')
	declare -g SRC_CMDLINE="loglevel=7 console=ttyS2,1500000 cgroup_enable=cpuset cgroup_memory=1 cgroup_enable=memory swapaccount=1"
fi

# For current/edge branches:
display_alert "$BOARD" "applying mainline configuration for $BOARD / $BRANCH" "info"
declare -g BOOT_SCENARIO="tpl-blob-atf-mainline" # Mainline ATF

# The segment LCD is not in the (upstream) board DT; it's an Armbian overlay. The vendor DT has it inline.
[[ "${BRANCH}" != vendor* ]] && declare -g DEFAULT_OVERLAYS="mekotronics-r58x-pro-lcd"

function post_family_config__meko_r58x_pro_use_mainline_uboot() {
	display_alert "$BOARD" "mainline u-boot overrides for $BOARD / $BRANCH" "info"

	declare -g BOOTCONFIG="mekotronics-r58x-pro-rk3588_defconfig" # mainline
	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"

	declare -g UBOOT_TARGET_MAP="BL31=bl31.elf ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}

	declare -g PLYMOUTH="no" # Disable plymouth as that only causes more confusion
}

# "rockchip-common: boot NVMe, SATA, USB, then eMMC last before PXE"
# include/configs/rockchip-common.h
# On the meko r58x_pro: mmc0 is eMMC; there is no SDcard reader @TODO yes there is
# Enumerating usb is pretty slow so do it after nvme
function pre_config_uboot_target__meko_r58x_pro_patch_rockchip_common_boot_order() {
	declare -a rockchip_uboot_targets=("nvme" "scsi" "usb" "mmc0" "pxe" "dhcp" "spi") # for future make-this-generic delight
	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: adjust boot order to '${rockchip_uboot_targets[*]}'" "info"
	sed -i -e "s/#define BOOT_TARGETS.*/#define BOOT_TARGETS \"${rockchip_uboot_targets[*]}\"/" include/configs/rockchip-common.h
	regular_git diff -u include/configs/rockchip-common.h || true
}

function pre_config_uboot_target__meko_r58x_pro_patch_uboot_dtsi_for_ums() {
	display_alert "u-boot for ${BOARD}" "u-boot: add to u-boot dtsi for UMS" "info" # avoid a patch, just append to the dtsi file
	# Create the meko-r58x-pro u-boot dtsi file with stuff for enabling gadget/otg/peripheral mode
	cat <<- EOD >> arch/arm/dts/rk3588-mekotronics-r58x-pro-u-boot.dtsi
		#include "rk3588-generic-u-boot.dtsi"
		&u2phy0 { status = "okay"; };
		&u2phy0_otg { status = "okay"; };
		&usbdp_phy0 { status = "okay"; };
		&usb_host0_xhci { dr_mode = "peripheral";  maximum-speed = "high-speed";  status = "okay"; };
	EOD
}

function post_config_uboot_target__extra_configs_for_meko_r58x_pro_mainline_environment_in_spi() {
	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable board-specific configs" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_MISC

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable preboot & flash user LED in preboot" "info"
	run_host_command_logged scripts/config --enable CONFIG_USE_PREBOOT
	run_host_command_logged scripts/config --set-str CONFIG_PREBOOT "'led WIFI on; sleep 0.1; led LAN on; sleep 0.1; led PWR on; sleep 0.1; led WIFI off; sleep 0.1; led LAN off; sleep 0.1;'" # double quotes required due to run_host_command_logged's quirks

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable EFI debugging commands" "info"
	run_host_command_logged scripts/config --enable CMD_EFIDEBUG
	run_host_command_logged scripts/config --enable CMD_NVEDIT_EFI

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable more filesystems support" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_BTRFS

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable more compression support" "info"
	run_host_command_logged scripts/config --enable CONFIG_LZO
	run_host_command_logged scripts/config --enable CONFIG_BZIP2
	run_host_command_logged scripts/config --enable CONFIG_ZSTD

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable gpio LED support" "info"
	run_host_command_logged scripts/config --enable CONFIG_LED
	run_host_command_logged scripts/config --enable CONFIG_LED_GPIO

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable networking cmds" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_NFS
	run_host_command_logged scripts/config --enable CONFIG_CMD_WGET
	run_host_command_logged scripts/config --enable CONFIG_CMD_DNS
	run_host_command_logged scripts/config --enable CONFIG_PROT_TCP
	run_host_command_logged scripts/config --enable CONFIG_PROT_TCP_SACK

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable LWIP (new networking stack)" "info"
	run_host_command_logged scripts/config --enable CONFIG_CMD_MII
	run_host_command_logged scripts/config --enable CONFIG_NET_LWIP

	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable MBed TLS stuff" "info"
	run_host_command_logged scripts/config --enable CONFIG_WGET_HTTPS
	run_host_command_logged scripts/config --enable CONFIG_WGET_CACERT
	#run_host_command_logged scripts/config --enable CONFIG_WGET_BUILTIN_CACERT # not yet
	run_host_command_logged scripts/config --enable CONFIG_MBEDTLS_LIB

	# UMS, RockUSB, gadget stuff
	display_alert "u-boot for ${BOARD}/${BRANCH}" "u-boot: enable UMS/RockUSB gadget" "info"
	declare -a enable_configs=("CONFIG_CMD_USB_MASS_STORAGE" "CONFIG_USB_GADGET" "USB_GADGET_DOWNLOAD" "CONFIG_USB_FUNCTION_ROCKUSB" "CONFIG_USB_FUNCTION_ACM" "CONFIG_CMD_ROCKUSB")
	for config in "${enable_configs[@]}"; do
		run_host_command_logged scripts/config --enable "${config}"
	done
	# Auto-enabled by the above, force off...
	run_host_command_logged scripts/config --disable USB_FUNCTION_FASTBOOT

	return 0
}

# Small systemd service and timer to drive the LCD display with the hour-minute of the current time.
# Deploy the script and the systemd service in the BSP. It'll be enabled below in the image.
function post_family_tweaks_bsp__meko_r58x_pro_lcd_clock_add_systemd_service() {
	display_alert "Extension: ${EXTENSION}: ${BOARD}" "adding LCD clock service and timer to BSP" "info"
	: "${destination:?destination is not set}"

	cat <<- 'LCD_CLOCK_SYSTEMD_SERVICE' > "$destination"/lib/systemd/system/lcd-clock.service
		[Unit]
		Description=Update segment LCD clock display
		ConditionPathExistsGlob=/sys/bus/platform/drivers/lcd-vk2c21/*/display
		[Service]
		Type=oneshot
		ExecStart=bash -c 'for d in /sys/bus/platform/drivers/lcd-vk2c21/*/display; do echo " $(date +%%H)-$(date +%%M) " > "$d"; done'
	LCD_CLOCK_SYSTEMD_SERVICE

	cat <<- 'LCD_CLOCK_SYSTEMD_TIMER' > "$destination"/lib/systemd/system/lcd-clock.timer
		[Unit]
		Description=Update segment LCD clock every minute
		[Timer]
		OnBootSec=5
		OnCalendar=*-*-* *:*:00
		AccuracySec=1s
		[Install]
		WantedBy=timers.target
	LCD_CLOCK_SYSTEMD_TIMER

	return 0
}

# udev marks every platform sound card SOUND_FORM_FACTOR=internal, so PipeWire/PulseAudio show all of them as "Built-in Audio".
# Name the mainline (edge/bleedingedge) cards after their ports instead; ID_PATH comes from the DT node names.
function post_family_tweaks_bsp__meko_r58x_pro_sound_card_names() {
	[[ "${BRANCH}" == *edge ]] || return 0
	display_alert "${BOARD}" "adding sound card names udev rule to BSP" "info"
	: "${destination:?destination is not set}"

	mkdir -p "${destination}"/etc/udev/rules.d
	cat <<- 'SOUND_CARD_NAMES_UDEV_RULES' > "${destination}"/etc/udev/rules.d/90-mekotronics-r58x-pro-sound-names.rules
		# Mekotronics R58X-Pro: name the sound cards after their ports.
		# udev marks every platform sound card SOUND_FORM_FACTOR=internal, so
		# PipeWire/PulseAudio show all of them as "Built-in Audio".
		SUBSYSTEM!="sound", GOTO="r58x_pro_sound_end"
		KERNEL!="card*", GOTO="r58x_pro_sound_end"
		ENV{ID_PATH}=="platform-hdmi0-sound", ENV{SOUND_FORM_FACTOR}="tv", ENV{ID_MODEL_FROM_DATABASE}="HDMI Out"
		ENV{ID_PATH}=="platform-dp1-sound", ENV{SOUND_FORM_FACTOR}="tv", ENV{ID_MODEL_FROM_DATABASE}="DisplayPort Out"
		ENV{ID_PATH}=="platform-dp0-sound", ENV{SOUND_FORM_FACTOR}="tv", ENV{ID_MODEL_FROM_DATABASE}="USB-C DisplayPort Out"
		ENV{ID_PATH}=="platform-hdmi-receiver-sound", ENV{SOUND_FORM_FACTOR}="", ENV{ID_MODEL_FROM_DATABASE}="HDMI In"
		ENV{ID_PATH}=="platform-analog-sound", ENV{SOUND_FORM_FACTOR}="headset", ENV{ID_MODEL_FROM_DATABASE}="Headphones / Mic"
		LABEL="r58x_pro_sound_end"
	SOUND_CARD_NAMES_UDEV_RULES

	return 0
}

# Enable the service created in the BSP above.
function post_family_tweaks__meko_r58x_pro_lcd_clock_service_in_image() {
	display_alert "Extension: ${EXTENSION}: ${BOARD}" "LCD clock timer in the image" "info"
	chroot_sdcard systemctl --no-reload enable "lcd-clock.timer"
	return 0
}

# armbian-firmware's qcom/ (~330 MiB: Qualcomm laptop/phone SoCs) is useless here (WiFi/BT is Broadcom): drop it from the image.
# The next armbian-firmware upgrade puts it back.
function post_customize_image__meko_r58x_pro_drop_qcom_firmware() {
	display_alert "$BOARD" "dropping /usr/lib/firmware/qcom from the image" "info"
	rm -rf "${SDCARD:?}/usr/lib/firmware/qcom"
}
