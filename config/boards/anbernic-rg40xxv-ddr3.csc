# Allwinner H700 handheld, 4" 640x480 MIPI-DSI, LPDDR3, WiFi/BT, mini-HDMI
# LPDDR3 units use a different U-Boot DRAM setup; LPDDR4 boards are
# covered by anbernic-rg40xxv.
#
# The stock firmware is built around a suspend-on-power-key model.  Armbian's
# generic rootfs tweak writes /etc/systemd/sleep.conf.d/00-disable.conf
# (AllowSuspend=no) for headless boards; opt into power management so logind
# can honour HandlePowerKey=suspend.
export POWER_MANAGEMENT_FEATURES=yes

BOARD_NAME="RG40XX V DDR3"
BOARD_VENDOR="anbernic"
BOARDFAMILY="sun50iw9"
BOARD_MAINTAINER="Novice-PG"
INTRODUCED="2026"
BOOTCONFIG="anbernic_rg40xxv_ddr3_defconfig"

BOOTBRANCH_BOARD="tag:v2026.10"
# The patcher picks up patch/u-boot/v2026.10-sunxi64/board_anbernic-rg40xxv-ddr3
# automatically; only the shared patch dir belongs here.
BOOTPATCHDIR="v2026.10-sunxi64"
BOOT_LOGO="desktop"
OVERLAY_PREFIX="sun50i-h616"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
FORCE_BOOTSCRIPT_UPDATE="yes"

# The v2 panel init sequence is required; the v1 firmware leaves the
# screen dark.
BOOT_FDT_FILE="sun50i-h700-anbernic-rg40xx-v-v2-panel.dtb"
SERIALCON="ttyS0"

# RTL8821CS WiFi needs NetworkManager (or another supplicant manager); the
# minimal rootfs ships without one.
PACKAGE_LIST_BOARD="network-manager rfkill"

function post_family_tweaks__anbernic_rg40xxv_ddr3_extras() {
	# The default 64M CMA is almost fully consumed by panfrost at idle
	# (CmaFree <2M), so cedrus/VA-API hardware decode of 720p fails with
	# "dma alloc of size ... failed".  Reserve 192M.
	if ! grep -qs '^extraargs=.*cma=' "${SDCARD}/boot/armbianEnv.txt"; then
		if grep -qs '^extraargs=' "${SDCARD}/boot/armbianEnv.txt"; then
			sed -i -E 's/^(extraargs=.*[^[:space:]])[[:space:]]*$/\1 cma=192M/' \
				"${SDCARD}/boot/armbianEnv.txt" || true
			grep -qs '^extraargs=.*cma=' "${SDCARD}/boot/armbianEnv.txt" || \
				sed -i -E 's/^(extraargs=.*)$/\1 cma=192M/' "${SDCARD}/boot/armbianEnv.txt" || true
		else
			echo 'extraargs=cma=192M' >> "${SDCARD}/boot/armbianEnv.txt"
		fi
	fi

	# Regenerate hwdb.bin for the joypad tags from bsp-cli.
	chroot_sdcard 'command -v systemd-hwdb >/dev/null && systemd-hwdb update; command -v udevadm >/dev/null && udevadm hwdb --update' || true

	# Analog-stick RGB ring.  The daemon owns /dev/ttyS2 and restores the
	# last colour, so start it at boot.
	mkdir -p "${SDCARD}/etc/systemd/system/multi-user.target.wants"
	ln -sf /etc/systemd/system/rg40xxv-rgb.service \
		"${SDCARD}/etc/systemd/system/multi-user.target.wants/rg40xxv-rgb.service"
	ln -sf /etc/systemd/system/rg40xxv-audio.service \
		"${SDCARD}/etc/systemd/system/multi-user.target.wants/rg40xxv-audio.service"
}
