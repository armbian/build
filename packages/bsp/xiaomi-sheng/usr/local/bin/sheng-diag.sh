#!/bin/bash
# Collects the boot facts that matter for bring-up into /boot/sheng-diag.txt,
# so a failed boot can be diagnosed without typing anything on the device:
# read the file from TWRP / a mounted partition.
set -u
out=/boot/sheng-diag.txt
{
	echo "== boot $(date -Is) =="
	echo "kernel: $(uname -r)"
	echo "cmdline: $(cat /proc/cmdline)"
	echo
	echo "== rfkill / 80211 =="
	command -v rfkill >/dev/null && rfkill list || echo "(no rfkill)"
	echo
	echo "== links =="
	ip -br link 2>/dev/null || true
	echo
	echo "== ath12k / nanosic modules =="
	lsmod | grep -Ei 'ath12k|cfg80211|mac80211|nanosic' || echo "(none loaded)"
	echo "modules on disk:"
	ls /lib/modules/$(uname -r)/kernel/drivers/net/wireless/ath/ 2>/dev/null || echo "  (no ath dir)"
	echo
	echo "== firmware =="
	if [ -d /lib/firmware/ath12k/WCN7850/hw2.0 ]; then
		ls -l /lib/firmware/ath12k/WCN7850/hw2.0/ | head -20
	else
		echo "  (missing ath12k/WCN7850)"
	fi
	if [ -d /lib/firmware/nanosic ]; then
		ls -l /lib/firmware/nanosic/
	else
		echo "  (missing nanosic)"
	fi
	echo
	echo "== persist / WLAN MAC =="
	findmnt /mnt/sheng-persist 2>/dev/null || echo "  persist not mounted"
	ls -l /lib/firmware/ath12k/WCN7850/hw2.0/wlan_mac.bin 2>/dev/null || echo "  no wlan_mac.bin link"
	echo
	echo "== failed units =="
	systemctl --failed --no-pager --no-legend 2>/dev/null || true
	echo
	echo "== sheng-wlan =="
	systemctl status sheng-wlan.service --no-pager -l 2>/dev/null | tail -15
	echo
	echo "== dmesg: relevant =="
	dmesg 2>/dev/null | grep -iE 'ath12k|cfg80211|nanosic|firmware|sheng-wlan' | tail -40
} > "$out" 2>&1
chmod 644 "$out"
