#!/bin/sh
# Wait for remoteproc0, start the E902 fan firmware once, and confirm it
# actually owns the core. When the Linux PWM fan overlay disables the E902,
# exit cleanly so the co-processor never competes for PL9.
set -e

rproc=/sys/class/remoteproc/remoteproc0
dt_status=/proc/device-tree/soc/remoteproc@7032000/status

if [ -r "$dt_status" ] && [ "$(tr -d '\000' < "$dt_status")" = "disabled" ]; then
	exit 0
fi

started=0
for i in $(seq 1 60); do
	if [ -r "$dt_status" ] && [ "$(tr -d '\000' < "$dt_status")" = "disabled" ]; then
		exit 0
	fi

	if [ -r "$rproc/state" ]; then
		state=$(cat "$rproc/state" 2>/dev/null || true)
		if [ "$state" != "running" ]; then
			[ "$started" -eq 0 ] || exit 1
			echo start > "$rproc/state" || exit 1
			started=1
		fi

		fw=$(cat "$rproc/firmware" 2>/dev/null || true)
		if [ "$fw" != "e902-firmware.elf" ]; then
			echo "remoteproc0 firmware is '$fw', expected e902-firmware.elf" >&2
			exit 1
		fi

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

exit 1
