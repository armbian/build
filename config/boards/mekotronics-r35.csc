# Rockchip RK3539 quad core 2GB LPDDR3 16GB eMMC 100M Ethernet USB2 HDMI CVBS IR TV box
declare -g BOARD_NAME="R35"
declare -g BOARD_VENDOR="mekotronics"
declare -g BOARDFAMILY="rk35xx"
declare -g BOARD_MAINTAINER=""
declare -g INTRODUCED="2026"
declare -g KERNEL_TARGET="vendor"
declare -g BOOT_FDT_FILE="rockchip/rk3539-mekotronics-r35.dtb"
declare -g IMAGE_PARTITION_TABLE="msdos"
declare -g SERIALCON="ttyS0:1500000" # uart0; the board DT drops the vendor fiq-debugger (no ttyFIQ0)

# No Armbian U-Boot: the factory Rockchip U-Boot on eMMC stays, and it boots Android by itself.
# Its 'source' rejects both boot.scr and plain boot.cmd, but its bootstd has the extlinux bootmeth.
# Write the image to a USB drive (that U-Boot doesn't see the microSD), hold Ctrl+C while powering on,
# then at the "=>" prompt:
#   bootflow scan -lb      (or: usb start; bootflow scan -l usb; bootflow select 0; bootflow boot)
# Its bootcmd can't do this unattended: after boot_android/boot_fit it runs distro_bootcmd, which is undefined.
# The vendor U-Boot rewrites console= args in the cmdline (console=tty1 gets dropped).
declare -g BOOTCONFIG="none"
declare -g SRC_EXTLINUX="yes"
declare -g SRC_CMDLINE="earlycon=uart8250,mmio32,0xfdc50000 console=tty1 console=ttyS0,1500000"

# U-Boot's extlinux passes the initrd raw (addr:size), so the mkimage-wrapped uInitrd won't do: use the plain
# initrd, through a /boot/initrd.img symlink that an initramfs hook keeps current (as 99-uboot does for uInitrd).
declare -g NAME_INITRD="initrd.img"

function post_family_tweaks_bsp__mekotronics_r35_initrd_img_symlink() {
	display_alert "$BOARD" "initramfs hook: /boot/initrd.img symlink for extlinux" "info"
	: "${destination:?destination is not set}"
	mkdir -p "${destination}/etc/initramfs/post-update.d"
	cat <<- 'INITRD_IMG_SYMLINK' > "${destination}/etc/initramfs/post-update.d/98-initrd-img-symlink"
		#!/bin/sh -e
		# $1 = kernel version, $2 = path of the initrd just generated
		echo "update-initramfs: Armbian: Symlinking $(basename "$2") to /boot/initrd.img" >&2
		ln -sfv "$(basename "$2")" /boot/initrd.img
		exit 0
	INITRD_IMG_SYMLINK
	chmod 755 "${destination}/etc/initramfs/post-update.d/98-initrd-img-symlink"
}

# SDIO WiFi/BT is a Seekwave SV6160LITE (SWT6621S), not the AP6275S the factory DT names: the driver is built with the
# vendor kernel (drivers_network.sh, driver_swt6621s) and autoloads by SDIO/platform alias. Firmware is in armbian-firmware
# as seekwave/<name>.mekotronics,r35.<ext>, which the driver finds by itself, before the generic names.

# armbian-firmware's qcom/ (~330 MiB: Qualcomm laptop/phone SoCs) is useless here: drop it from the image. The next
# armbian-firmware upgrade puts it back.
function post_customize_image__mekotronics_r35_drop_qcom_firmware() {
	display_alert "$BOARD" "dropping /usr/lib/firmware/qcom from the image" "info"
	rm -rf "${SDCARD:?}/usr/lib/firmware/qcom"
}

# Predictable interface names: the DT's ethernet0 alias makes the FEPHY end0.
function post_family_config__mekotronics_r35_predictable_ifnames() {
	declare -g MAIN_CMDLINE="${MAIN_CMDLINE/ net.ifnames=0/}"
}
