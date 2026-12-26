#!/bin/sh
# Back up, flash or restore the ABL partitions (abl_a, abl_b) with OpenABL.
# Run as root on the device, from Android or Linux: sh openabl.sh backup|flash|restore
set -e

dir=$(cd "$(dirname "$0")" && pwd)

part() {
	for p in "/dev/block/by-name/$1" "/dev/disk/by-partlabel/$1"; do
		if [ -e "$p" ]; then
			echo "$p"
			return 0
		fi
	done
	echo "Partition $1 not found." >&2
	return 1
}

# Size in bytes of a file or a partition.
size_of() {
	wc -c < "$1" | tr -d ' '
}

# A backup is complete when it has the size of its partition.
need_backup() {
	for s in a b; do
		img="$dir/abl_$s.img"
		if [ ! -s "$img" ]; then
			echo "$img not found. Run: sh $0 backup" >&2
			exit 1
		fi
		p=$(part "abl_$s")
		if [ "$(size_of "$img")" != "$(size_of "$p")" ]; then
			echo "$img is incomplete: its size is not the size of $p." >&2
			exit 1
		fi
	done
}

# The chipset of this device, for example SM8250. Empty if unknown.
device_chipset() {
	soc=""
	if command -v getprop > /dev/null; then
		soc=$(getprop ro.soc.model)
	elif [ -r /sys/devices/soc0/machine ]; then
		soc=$(cat /sys/devices/soc0/machine)
	fi
	echo "$soc" | tr '[:lower:]' '[:upper:]'
}

device_model() {
	if command -v getprop > /dev/null; then
		getprop ro.product.model
	elif [ -r /proc/device-tree/model ]; then
		tr -d '\0' < /proc/device-tree/model
	fi
}

case "$1" in
	backup)
		# Keep a complete backup. A retry creates only the missing one.
		for s in a b; do
			img="$dir/abl_$s.img"
			if [ -e "$img" ] && [ "$(size_of "$img")" != "$(size_of "$(part "abl_$s")")" ]; then
				echo "$img is incomplete. Not overwritten. Move it away, then run the backup again." >&2
				exit 1
			fi
		done
		for s in a b; do
			if [ -e "$dir/abl_$s.img" ]; then
				echo "$dir/abl_$s.img is complete. Kept."
				continue
			fi
			p=$(part "abl_$s")
			# Publish the backup only after a complete copy.
			rm -f "$dir/abl_$s.img.tmp"
			dd if="$p" of="$dir/abl_$s.img.tmp" bs=1M
			if [ "$(size_of "$dir/abl_$s.img.tmp")" != "$(size_of "$p")" ]; then
				rm -f "$dir/abl_$s.img.tmp"
				echo "The backup of $p is incomplete." >&2
				exit 1
			fi
			mv "$dir/abl_$s.img.tmp" "$dir/abl_$s.img"
		done
		sync
		echo "Backup done. Copy abl_a.img and abl_b.img to a safe place."
		;;
	flash)
		need_backup
		set -- "$dir"/abl_signed-*.elf
		if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
			echo "Expected one abl_signed-*.elf in $dir." >&2
			exit 1
		fi
		elf=$1
		(cd "$dir" && sha256sum -c "$(basename "$elf").sha256")
		# The release names each image after its chipset: abl_signed-SM8250.elf.
		chipset=$(basename "$elf" .elf)
		chipset=${chipset#abl_signed-}
		soc=$(device_chipset)
		if [ -n "$soc" ] && [ "$soc" != "$chipset" ]; then
			echo "$elf is for $chipset, but this device is $soc." >&2
			exit 1
		fi
		echo "Device: $(device_model) (chipset: ${soc:-unknown})"
		echo "Image: $elf"
		echo "Targets: $(part abl_a) $(part abl_b)"
		printf 'Type %s to write the image: ' "$chipset"
		read -r answer
		if [ "$answer" != "$chipset" ]; then
			echo "Not confirmed. Nothing written." >&2
			exit 1
		fi
		size=$(wc -c < "$elf")
		want=$(sha256sum < "$elf" | cut -d ' ' -f 1)
		for s in a b; do
			p=$(part "abl_$s")
			dd if="$elf" of="$p" bs=1M
			sync
			got=$(head -c "$size" "$p" | sha256sum | cut -d ' ' -f 1)
			if [ "$got" != "$want" ]; then
				echo "$p does not match $elf after the write. Do not restart. Run: sh $dir/openabl.sh restore" >&2
				exit 1
			fi
		done
		echo "OpenABL is on abl_a and abl_b."
		;;
	restore)
		need_backup
		for s in a b; do
			p=$(part "abl_$s")
			dd if="$dir/abl_$s.img" of="$p" bs=1M
		done
		sync
		echo "The backup is on abl_a and abl_b."
		;;
	*)
		echo "Usage: sh $0 backup|flash|restore" >&2
		exit 2
		;;
esac
