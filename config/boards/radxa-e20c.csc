# Rockchip RK3528 quad core 1-2GB SoC 2xGBe 8GB eMMC
BOARD_NAME="E20C"
BOARD_VENDOR="radxa"
BOARDFAMILY="rk35xx"
BOOTCONFIG="radxa_e20c_rk3528_defconfig"
BOARD_MAINTAINER="mattx433"
INTRODUCED="2024"
KERNEL_TARGET="edge,vendor"
KERNEL_TEST_TARGET="edge,vendor"
BOOT_FDT_FILE="rockchip/rk3528-radxa-e20c.dtb"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
HAS_VIDEO_OUTPUT="no"
DEFAULT_CONSOLE="serial"

function post_family_config__radxa_e20c_mainline() {
	[[ "${BRANCH}" == vendor* ]] && return 0

	display_alert "$BOARD" "Using mainline u-boot for $BOARD / $BRANCH" "info"

	declare -g DDR_BLOB="rk35/rk3528_ddr_1056MHz_v1.14.bin"
	declare -g BL31_BLOB="rk35/rk3528_bl31_v1.21.elf"

	declare -g BOOTDELAY=1
	declare -g BOOTSOURCE="https://github.com/u-boot/u-boot.git"
	declare -g BOOTBRANCH="tag:v2026.10"
	declare -g BOOTPATCHDIR="v2026.10"
	declare -g BOOTDIR="u-boot-${BOARD}"
	declare -g BOOTCONFIG="radxa-e20c-rk3528_defconfig"

	# RK3528 has no mainline TF-A support.
	declare -g UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd

	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}

	declare -g BOOTSCRIPT="boot-rockchip64-ttyS0.cmd:boot.cmd"
	declare -g SERIALCON="ttyS0"
}

function post_family_tweaks_bsp__enable_leds_radxa-e20c() {
	display_alert "Creating board support LEDs config for $BOARD"

	if [[ "${BRANCH}" == vendor* ]]; then
		cat <<- EOF > "${destination}"/etc/armbian-leds.conf
			[/sys/class/leds/lan-led]
			trigger=netdev
			interval=50
			brightness=1
			link=1
			tx=1
			rx=1
			device_name=end1

			[/sys/class/leds/mmc1::]
			trigger=mmc1
			brightness=1

			[/sys/class/leds/sys-led]
			trigger=heartbeat
			brightness=1
			invert=0

			[/sys/class/leds/wan-led]
			trigger=netdev
			interval=50
			brightness=1
			link=1
			tx=1
			rx=1
			device_name=enp1s0
		EOF
		return 0
	fi

	# Rule 81 runs after 80-net-setup-link.rules.
	# $name is then the final interface name.
	mkdir -p "${destination}"/etc/udev/rules.d/
	cat <<- 'EOF' > "${destination}"/etc/udev/rules.d/81-radxa-e20c-leds.rules
		ACTION=="add", SUBSYSTEM=="net", DRIVERS=="rk_gmac-dwmac", RUN{builtin}+="kmod load ledtrig-netdev", RUN+="/bin/sh -c 'echo netdev > /sys/class/leds/green:lan/trigger; echo $name > /sys/class/leds/green:lan/device_name; echo 1 > /sys/class/leds/green:lan/link; echo 1 > /sys/class/leds/green:lan/tx; echo 1 > /sys/class/leds/green:lan/rx'"
		ACTION=="add", SUBSYSTEM=="net", DRIVERS=="r8169", RUN{builtin}+="kmod load ledtrig-netdev", RUN+="/bin/sh -c 'echo netdev > /sys/class/leds/green:wan/trigger; echo $name > /sys/class/leds/green:wan/device_name; echo 1 > /sys/class/leds/green:wan/link; echo 1 > /sys/class/leds/green:wan/tx; echo 1 > /sys/class/leds/green:wan/rx'"
	EOF
}
