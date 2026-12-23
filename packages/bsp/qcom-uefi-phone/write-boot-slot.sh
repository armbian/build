# SPDX-License-Identifier: GPL-2.0
# shellcheck shell=bash
# Board installers verify the staged file and provide fail().

qcom_write_boot_slot() {
	local staged="$1" image="$2" dry_run="$3"
	local slot="" argument label target device_path driver ufs image_size partition_size
	local -a cmdline

	read -r -a cmdline < /proc/cmdline
	for argument in "${cmdline[@]}"; do
		case "$argument" in
			slot_suffix=*)
				[[ -z "$slot" ]] || fail "Duplicate slot_suffix in /proc/cmdline"
				slot="${argument#slot_suffix=}"
				[[ "$slot" == _a || "$slot" == _b ]] || fail "Invalid slot_suffix in /proc/cmdline"
				;;
		esac
	done
	[[ -n "$slot" ]] || fail "Missing slot_suffix in /proc/cmdline"

	label="boot${slot}"
	target=$(blkid -c /dev/null -t "PARTLABEL=$label" -o device) || fail "Cannot find $label"
	[[ -n "$target" && "$target" != *$'\n'* ]] || fail "Expected one $label partition"
	target=$(readlink -f "$target") || fail "Cannot resolve $label"
	[[ -b "$target" && $(blkid -c /dev/null -s PARTLABEL -o value "$target") == "$label" ]] ||
		fail "Partition label mismatch"

	# Reject matching labels on USB drives and other non-UFS devices.
	device_path=$(readlink -f "/sys/class/block/${target##*/}") || fail "Cannot inspect target device"
	ufs=no
	while [[ "$device_path" == /sys/* ]]; do
		driver=$(readlink "$device_path/driver" || true)
		case "${driver##*/}" in ufshcd*) ufs=yes; break ;; esac
		device_path="${device_path%/*}"
	done
	[[ "$ufs" == yes ]] || fail "Target is not on UFS"
	image_size=$(stat -c %s -- "$staged")
	partition_size=$(blockdev --getsize64 "$target")
	[[ "$image_size" -ge 4096 && "$image_size" -le "$partition_size" ]] ||
		fail "Image does not fit the boot partition"

	printf 'Write %s (%s bytes) to %s (%s)\n' "$image" "$image_size" "$target" "$label"
	[[ "$dry_run" == yes ]] && return 0
	[[ "$dry_run" == no ]] || fail "Invalid dry-run mode"
	dd "if=$staged" "of=$target" bs=4M conv=notrunc,fsync status=progress || fail "U-Boot write failed"
	cmp -n "$image_size" -- "$staged" "$target" || fail "Readback verification failed"
	printf 'U-Boot write and readback verification complete.\n'
}
