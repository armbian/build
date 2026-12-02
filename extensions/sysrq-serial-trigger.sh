#!/usr/bin/env bash
# @description Enables Magic SysRq over the serial console so an operator can sync, remount read-only, reboot or enter KDB on a hung headless board. `SYSRQ_SERIAL_DEFAULT=on` (default) enables every SysRq command from boot, so BREAK followed by a command key acts at once; `off` keeps SysRq disabled until BREAK and `SYSRQ_SERIAL_SEQUENCE` (default `sysrq`) enable it, for consoles that pick up line noise. Also raises U-Boot `BOOTDELAY` to 5.

#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Igor Velkov
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#
# Enable Magic SysRq through the serial console for headless boards. Without
# this, kernel hangs (NFS deadlocks, ATA error-handler corner cases on Helios64,
# etc.) leave you with no way out except the hardware-watchdog timeout or a
# physical reset. With it, an operator on the serial console can sync,
# remount-RO and reboot from any kernel state where interrupts still flow.
#
# This extension only enables the operator-console *surface*. To make the
# tracebacks and KGDB sessions reachable through that surface actually
# informative (rather than streams of hex addresses), pair with the
# `kernel-debug-tiers` extension which adds BTF, hung-task detection,
# pstore/ramoops, and KGDB symbol resolution.
#
# How the kernel treats BREAK on the serial console (serial_core, sysrq.c):
# - kernel.sysrq != 0: the first key after BREAK is a SysRq command. A bitmask
#   value (Debian/Ubuntu ship 176: sync, remount, reboot/poweroff) refuses the
#   commands it does not include, `g` (KDB) among them.
# - kernel.sysrq == 0: a single key after BREAK is ignored. BREAK followed by
#   CONFIG_MAGIC_SYSRQ_SERIAL_SEQUENCE, each key within 5 s of the previous one,
#   sets kernel.sysrq to 1 until reboot; then BREAK and a key run a command.
#   An empty sequence leaves no way to enable SysRq from the serial console.
# The sequence came from boards whose disconnected serial line produces BREAK
# and garbage (commit 68af43173d3f): SysRq stays off, so noise cannot reboot
# the board, and an operator can still turn it on in the field.
#
# SYSRQ_SERIAL_DEFAULT selects one of these modes:
#
#   on  (default) — for lab and debugging consoles that an operator watches.
#       MAGIC_SYSRQ_DEFAULT_ENABLE=1 and kernel.sysrq = 1: every command, KDB
#       included, from boot. A BREAK the operator did not intend, for example
#       from replugging the serial adapter, followed by a stray character runs
#       that character as a command.
#   off — for boards whose console may be disconnected, floating or noisy.
#       MAGIC_SYSRQ_DEFAULT_ENABLE=0 and kernel.sysrq = 0, overriding the
#       distribution mask: stray BREAKs do nothing until the operator sends the
#       sequence.
#
# Usage — add to your userpatches config (e.g. `userpatches/config-my.conf`):
#
#     enable_extension "sysrq-serial-trigger"
#     # SYSRQ_SERIAL_DEFAULT=off       # optional, see above
#     # SYSRQ_SERIAL_SEQUENCE=sysrq    # optional, the enabling sequence
#
# Or pass on the build CLI for a one-off run:
#
#     ./compile.sh build BOARD=helios64 BRANCH=edge \
#         ENABLE_EXTENSIONS=sysrq-serial-trigger SYSRQ_SERIAL_DEFAULT=off
#
# Operator workflow (picocom escape Ctrl-A, BREAK is `Ctrl-A \`; tio `Ctrl-T b`):
#   on:  BREAK, then a command key — `h` lists the commands, `s` syncs,
#        `g` enters KDB (needs kgdboc), `b` reboots.
#   off: BREAK, then type the sequence (`sysrq`); the kernel logs
#        "SysRq is enabled by magic sequence". Then BREAK and a command key.
#   The serial adapter has to send a real BREAK. Some cannot: a CP2102N needs
#   an external pull-down on TXD for it (datasheet section "Sending Break
#   Signaling").
#
# To use a different sequence, override SYSRQ_SERIAL_SEQUENCE; pick something
# that does not occur in normal output of anything you care about (logging,
# dialog, etc.).

function _sysrq_serial_trigger_check_default() {
	case "${1}" in
		on | off) ;;
		*) exit_with_error "${EXTENSION}: SYSRQ_SERIAL_DEFAULT='${1}' is invalid" "use on (lab and debugging, the default) or off (SysRq enabled by BREAK and SYSRQ_SERIAL_SEQUENCE)" ;;
	esac
}

function custom_kernel_config__sysrq_serial_trigger() {
	declare mode="${SYSRQ_SERIAL_DEFAULT:-on}"
	_sysrq_serial_trigger_check_default "${mode}"
	# Default "sysrq": printable, easy to type, and passes through Bash/sed without
	# escaping. Kernel matches bytes verbatim against serial input after BREAK.
	declare seq="${SYSRQ_SERIAL_SEQUENCE-sysrq}"
	if [[ "${mode}" == "off" && -z "${seq}" ]]; then
		exit_with_error "${EXTENSION}: SYSRQ_SERIAL_SEQUENCE must not be empty with SYSRQ_SERIAL_DEFAULT=off" \
			"SysRq starts disabled and only the sequence after BREAK enables it; pick a non-empty sequence (default: sysrq)"
	fi
	display_alert "${EXTENSION}: enabling SysRq over serial" "SYSRQ_SERIAL_DEFAULT=${mode}, sequence='${seq}' after BREAK" "info"
	opts_y+=("MAGIC_SYSRQ" "MAGIC_SYSRQ_SERIAL")
	# 1 = SYSRQ_ENABLE_ALL (kernel special-case, not bit 1); 0 = disabled until
	# kernel.sysrq or the serial sequence enables it.
	# shellcheck disable=SC2034 # opts_val is read by armbian_kernel_config_apply_opts_from_arrays
	if [[ "${mode}" == "on" ]]; then
		opts_val["MAGIC_SYSRQ_DEFAULT_ENABLE"]="1"
	else
		opts_val["MAGIC_SYSRQ_DEFAULT_ENABLE"]="0"
	fi
	# Armbian has no opts_str[] equivalent for string kconfig options — opts_val[]
	# dispatches via --set-val which truncates strings to "" (it is designed for
	# numeric/hex values only). Use kernel_config_set_string directly; it calls
	# --set-str and registers the value in kernel_config_modifying_hashes.
	# Two-phase guard: kernel_config_set_string requires an unpacked source tree;
	# in the hash-only phase (.config absent) add to hashes manually instead.
	if [[ -f .config ]]; then
		kernel_config_set_string "MAGIC_SYSRQ_SERIAL_SEQUENCE" "${seq}"
	else
		kernel_config_modifying_hashes+=("MAGIC_SYSRQ_SERIAL_SEQUENCE=\"${seq}\"")
	fi
}

# U-Boot autoboot timing — give the operator a real chance to interrupt.
# Default Armbian u-boot prints "Hit any key to stop autoboot: 0" — i.e.
# a 1-second window that's effectively unusable. BOOTDELAY=5 gives a 5-second
# countdown; AUTOBOOT_NEVER_TIMEOUT means a single keypress freezes the
# countdown entirely so the operator can take their time after that. The
# trade-off is +5s on every cold boot — acceptable for headless servers,
# probably annoying for kiosks. Comment out this whole function to revert.
function post_config_uboot_target__sysrq_serial_uboot_autoboot() {
	display_alert "${EXTENSION}: u-boot BOOTDELAY=5 + AUTOBOOT_NEVER_TIMEOUT" "give the operator 5s to grab the prompt; pause forever after first keypress" "info"
	# `scripts/config` is u-boot's own kbuild helper (same script as Linux uses).
	# It handles "is not set" → enabled and value-overrides correctly without
	# depending on which form the line currently takes.
	run_host_command_logged ./scripts/config --set-val CONFIG_BOOTDELAY 5
	run_host_command_logged ./scripts/config --enable CONFIG_AUTOBOOT_NEVER_TIMEOUT
}

# Distro defaults (Debian/Ubuntu /usr/lib/sysctl.d/55-magic-sysrq.conf) set
# kernel.sysrq to 176. The 60- file overrides it in sysctl.d lexical order:
# 1 enables every command for SYSRQ_SERIAL_DEFAULT=on; 0 for off, because
# with a bitmask the serial sequence never runs and `g` (KDB) stays refused.
function post_customize_image__sysrq_serial_trigger_userland() {
	declare conf="${SDCARD}/etc/sysctl.d/60-armbian-sysrq.conf"
	declare mode="${SYSRQ_SERIAL_DEFAULT:-on}" value
	_sysrq_serial_trigger_check_default "${mode}"
	if [[ "${mode}" == "on" ]]; then
		value=1
	else
		value=0
	fi
	display_alert "${EXTENSION}: setting kernel.sysrq" "${conf##*/} (kernel.sysrq=${value}, SYSRQ_SERIAL_DEFAULT=${mode})" "info"
	cat > "${conf}" <<- SYSCTL_CONF
		# Installed by the Armbian sysrq-serial-trigger extension
		# (SYSRQ_SERIAL_DEFAULT=${mode}); overrides 55-magic-sysrq.conf (176).
		# 1: every SysRq command, BREAK and a key on the serial console.
		# 0: disabled until BREAK and the serial sequence enable it.
		kernel.sysrq = ${value}
	SYSCTL_CONF
}
