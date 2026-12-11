#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Run inside the image rootfs to collect its matching binaries and modules.
set -eo pipefail
version=$1
output=$2
source_dir=$(dirname "$(readlink -f "$0")")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export DESTDIR="$work/root" MODULESDIR="/lib/modules/$version"
export verbose=n
export __MODULES_TO_ADD="$work/modules"
mkdir -p "$DESTDIR"/{usr/bin,usr/sbin,usr/lib/modules,etc,proc,sys,dev,run,tmp}
mkdir -m700 "$DESTDIR/root"
ln -s usr/bin "$DESTDIR/bin"
ln -s usr/sbin "$DESTDIR/sbin"
ln -s usr/lib "$DESTDIR/lib"
mknod -m600 "$DESTDIR/dev/console" c 5 1
mknod -m666 "$DESTDIR/dev/null" c 1 3
: > "$__MODULES_TO_ADD"
. /usr/share/initramfs-tools/hook-functions

copy_exec /usr/bin/busybox /bin/busybox
ln -s busybox "$DESTDIR/bin/sh"
for executable in /bin/bash /bin/ip /usr/bin/nohup /usr/bin/pgrep \
	/usr/bin/unudhcpd /usr/sbin/dropbear /usr/sbin/modprobe \
	/usr/sbin/parted /usr/sbin/sfdisk /usr/sbin/blkid /usr/bin/lsblk \
	/usr/sbin/mkfs.fat /usr/sbin/fsck.fat /usr/sbin/mkfs.ext4 /usr/sbin/e2fsck; do
	copy_exec "$executable"
done
copy_exec /usr/local/bin/setup-usbgadget-network.sh
copy_file config /etc/protocols
[[ -e "$DESTDIR/sbin/modprobe" ]] || ln -s ../usr/sbin/modprobe "$DESTDIR/sbin/modprobe"
if [[ -x /usr/lib/openssh/sftp-server ]]; then
	copy_exec /usr/lib/openssh/sftp-server
fi

# Include storage and USB providers, without the desktop and GPU firmware.
for directory in bus clk extcon firmware i2c interconnect irqchip mfd nvmem \
	phy pinctrl power/reset regulator reset scsi soc spmi ufs usb; do
	copy_modules_dir "kernel/drivers/$directory"
done
for filesystem in ext4 fat nls; do
	copy_modules_dir "kernel/fs/$filesystem"
done
manual_add_modules simpledrm
manual_add_modules hid-xiaomi-elish
apply_add_modules
mkdir -p "$DESTDIR/lib/modules/$version"
for file in modules.builtin modules.builtin.modinfo modules.order; do
	cp "$MODULESDIR/$file" "$DESTDIR/lib/modules/$version/"
done
depmod -b "$DESTDIR" "$version"

printf 'root:x:0:0:Elish recovery:/root:/bin/sh\n' > "$DESTDIR/etc/passwd"
printf 'root:x:0:\n' > "$DESTDIR/etc/group"
printf 'passwd: files\ngroup: files\nshadow: files\nhosts: files dns\n' > "$DESTDIR/etc/nsswitch.conf"
if [[ -s /root/.ssh/authorized_keys ]]; then
	mkdir -m700 "$DESTDIR/root/.ssh"
	install -m600 /root/.ssh/authorized_keys "$DESTDIR/root/.ssh/authorized_keys"
fi
# Published recovery password (1234). Keep the rootfs password out of recovery.
recovery_password_hash='$6$ArmbianElishRC$Nm90QXHvePN5kANo1y2XzF1vlkyJV2kAUAEizsKWlIDMgHiMu.pV9zNw0EIvPqn5hXFuUdnqTv46onyt2smVs0'
printf 'root:%s:1:0:99999:7:::\n' "$recovery_password_hash" > "$DESTDIR/etc/shadow"
chmod 600 "$DESTDIR/etc/shadow"
install -m755 "$source_dir/init" "$DESTDIR/init"
(cd "$DESTDIR"; find . -print0 | LC_ALL=C sort -z | cpio --null -o -H newc --owner=0:0 | gzip -n -1) > "$output"
