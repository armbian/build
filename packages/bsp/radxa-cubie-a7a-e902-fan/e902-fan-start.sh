#!/bin/sh
# Wait for remoteproc0, start the E902 fan firmware once, and confirm it
# actually owns the core. If the E902 node is disabled in the device tree,
# exit cleanly so the co-processor never competes for PL9.
set -e

rproc=/sys/class/remoteproc/remoteproc0
dt_status=/proc/device-tree/soc/remoteproc@7032000/status
started=0

fail() {
	echo "$1" >&2
	if [ "$started" -eq 1 ] && [ -w "$rproc/state" ]; then
		cur=$(cat "$rproc/state" 2>/dev/null || true)
		if [ "$cur" = "running" ]; then
			echo stop > "$rproc/state" 2>/dev/null || true
		fi
	fi
	exit 1
}

for i in $(seq 1 60); do
	if [ -r "$dt_status" ] && [ "$(tr -d '\000' < "$dt_status")" = "disabled" ]; then
		exit 0
	fi

	# Validate the selected firmware before writing anything to state.
	if [ -r "$rproc/firmware" ]; then
		fw=$(cat "$rproc/firmware" 2>/dev/null || true)
		[ "$fw" = "e902-firmware.elf" ] || fail "remoteproc0 firmware is '$fw', expected e902-firmware.elf"
	fi

	if [ -r "$rproc/state" ]; then
		state=$(cat "$rproc/state" 2>/dev/null || true)
		if [ "$state" != "running" ]; then
			[ "$started" -eq 0 ] || fail "remoteproc0 failed to reach running state"
			echo start > "$rproc/state" 2>/dev/null || fail "failed to start remoteproc0"
			started=1
		fi

		fw=$(cat "$rproc/firmware" 2>/dev/null || true)
		[ "$fw" = "e902-firmware.elf" ] || fail "remoteproc0 firmware is '$fw', expected e902-firmware.elf"

		trace=/sys/kernel/debug/remoteproc/remoteproc0/trace0
		if [ -r "$trace" ]; then
			if grep -q '\[fan\]' "$trace" 2>/dev/null; then
				exit 0
			fi
		elif [ "$state" = "running" ]; then
			exit 0
		fi
	fi
	sleep 1
done

fail "timed out waiting for the E902 fan firmware"
