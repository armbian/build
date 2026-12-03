#!/usr/bin/env bash
# @description Enables Magic SysRq on the serial console of a headless board: sync, read-only remount, reboot, KDB. `SYSRQ_SERIAL_DEFAULT=on` (default) enables every SysRq command from boot: BREAK and a command key act at once. `off` keeps SysRq disabled until BREAK and `SYSRQ_SERIAL_SEQUENCE` (default `sysrq`) enable it. Use `off` on consoles that pick up line noise. The separate package `armbian-serial-debug` ships `kernel.sysrq` and a boot service that attaches KGDB to the serial console. Also raises U-Boot `BOOTDELAY` to 5.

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
# How the kernel treats BREAK on the serial console (serial_core, sysrq.c).
# - kernel.sysrq != 0: the first key after BREAK is a SysRq command. A bitmask
#   value (Debian/Ubuntu ship 176: sync, remount, reboot/poweroff) refuses the
#   commands it does not include, `g` (KDB) among them.
# - kernel.sysrq == 0: a single key after BREAK is ignored. BREAK and then
#   CONFIG_MAGIC_SYSRQ_SERIAL_SEQUENCE, each key within 5 s of the previous one,
#   set kernel.sysrq to 1. It stays 1 until reboot; then BREAK and a key run a command.
#   An empty sequence leaves no way to enable SysRq from the serial console.
# The sequence came from boards whose disconnected serial line produces BREAK
# and garbage (commit 68af43173d3f). SysRq stays off, so noise cannot reboot
# the board. An operator can still turn it on in the field.
#
# SYSRQ_SERIAL_DEFAULT selects one of these modes:
#
#   on  (default) — for lab and debugging consoles that an operator watches.
#       MAGIC_SYSRQ_DEFAULT_ENABLE=1 and kernel.sysrq = 1: every command, KDB
#       included, from boot. Replugging the serial adapter can send a BREAK.
#       A stray character after it then runs as a command.
#   off — for boards whose console may be disconnected, floating or noisy.
#       MAGIC_SYSRQ_DEFAULT_ENABLE=0 and kernel.sysrq = 0, overriding the
#       distribution mask: stray BREAKs do nothing until the operator sends the
#       sequence.
#
# The package armbian-serial-debug ships the kernel.sysrq setting and
# armbian-kgdboc.service. The service attaches KGDB to the serial console at boot.
# The package is built next to the kernel packages. Its contents do not depend
# on the kernel, so one name serves every branch and family.
# Images get it installed. A running board adds it with `dpkg -i` and drops it
# with `dpkg -r`; the BSP stays untouched. KGDB stays attached until reboot.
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
# To use a different sequence, override SYSRQ_SERIAL_SEQUENCE. Pick a string
# that never occurs in normal console output (logging, dialog, etc.).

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

# The serial debug kit ships as a package of its own next to the kernel packages.
# A board installs or removes it with dpkg and keeps its BSP and base-files.
function _sysrq_serial_trigger_package_active() {
	[[ "${KERNEL_DTB_ONLY:-"no"}" != "yes" ]]
}

function artifact_kernel_extra_packages__sysrq_serial_trigger() {
	_sysrq_serial_trigger_package_active || return 0
	# shellcheck disable=SC2034 # artifact_map_packages is obtain_complete_artifact()'s
	artifact_map_packages+=(["armbian-serial-debug"]="armbian-serial-debug")
	return 0
}

# The framework hashes hook bodies, not the callback that writes the package.
# The SRQ version part hashes the callback, so a change to it rebuilds the package.
function artifact_kernel_version_parts__sysrq_serial_trigger() {
	_sysrq_serial_trigger_package_active || return 0
	declare srq_hash
	srq_hash="$(declare -f _sysrq_serial_trigger_deb_callback | sha256sum | cut -d' ' -f1)"
	# shellcheck disable=SC2034 # artifact_version_parts is artifact_kernel_prepare_version()'s
	artifact_version_parts["SRQ"]="${srq_hash:0:4}"
	artifact_version_part_order+=("0096-SRQ")
}

function pre_package_kernel_image__sysrq_serial_trigger() {
	_sysrq_serial_trigger_package_active || return 0
	declare saved_cwd="${PWD}" # create_kernel_deb() ends up in ${SRC}
	# shellcheck disable=SC2154 # debs_target_dir is prepare_kernel_packaging_debs()'s
	create_kernel_deb "armbian-serial-debug" "${debs_target_dir}" _sysrq_serial_trigger_deb_callback "armbian-serial-debug"
	cd "${saved_cwd}" || exit_with_error "${EXTENSION}: can't cd back" "${saved_cwd}"
	return 0
}

# Distro defaults (Debian/Ubuntu /usr/lib/sysctl.d/55-magic-sysrq.conf) set
# kernel.sysrq to 176. The 60- file overrides it in sysctl.d lexical order.
# SYSRQ_SERIAL_DEFAULT=on writes 1: every command. off writes 0: with a
# bitmask the serial sequence never runs, and `g` (KDB) stays refused.
# armbian-kgdboc attaches KGDB to the serial console from console= at boot,
# unless bootargs set kgdboc=. Without KGDB in the kernel it does nothing.
# create_kernel_deb() callback; package_directory, package_DEBIAN_dir and package_name come from the caller.
# shellcheck disable=SC2154
function _sysrq_serial_trigger_deb_callback() {
	declare mode="${SYSRQ_SERIAL_DEFAULT:-on}" value
	_sysrq_serial_trigger_check_default "${mode}"
	if [[ "${mode}" == "on" ]]; then
		value=1
	else
		value=0
	fi
	display_alert "${EXTENSION}: packaging the serial debug kit" "kernel.sysrq=${value} (SYSRQ_SERIAL_DEFAULT=${mode}), armbian-kgdboc" "info"
	# A package default, like 55-magic-sysrq.conf: dpkg -r removes it, and /etc/sysctl.d can still override it.
	mkdir -p "${package_directory}/usr/lib/sysctl.d" "${package_directory}/usr/lib/armbian" \
		"${package_directory}/usr/lib/systemd/system/sysinit.target.wants"

	cat > "${package_directory}/usr/lib/sysctl.d/60-armbian-sysrq.conf" <<- SYSCTL_CONF
		# Installed by ${package_name} (SYSRQ_SERIAL_DEFAULT=${mode});
		# overrides 55-magic-sysrq.conf (176).
		# 1: every SysRq command, BREAK and a key on the serial console.
		# 0: disabled until BREAK and the serial sequence enable it.
		kernel.sysrq = ${value}
	SYSCTL_CONF

	cat > "${package_directory}/usr/lib/armbian/armbian-kgdboc" <<- 'KGDBOC_SCRIPT'
		#!/bin/sh
		# Attach KGDB/KDB to the serial console unless bootargs chose a port.
		param=/sys/module/kgdboc/parameters/kgdboc
		[ -w "${param}" ] || exit 0
		grep -q 'kgdboc=' /proc/cmdline && exit 0
		port=
		for arg in $(cat /proc/cmdline); do
			case "${arg}" in
				console=tty[A-Z]*) port="${arg#console=}" ;;
			esac
		done
		if [ -z "${port}" ]; then
			for dev in $(cat /sys/class/tty/console/active 2> /dev/null); do
				case "${dev}" in tty[A-Z]*) port="${dev}" ;; esac
			done
		fi
		[ -n "${port}" ] || exit 0
		tty="${port%%,*}"
		baud=""
		[ "${tty}" = "${port}" ] || baud="${port#*,}"
		baud="${baud%%[!0-9]*}"
		echo "${tty}${baud:+,${baud}}" > "${param}"
	KGDBOC_SCRIPT
	chmod 755 "${package_directory}/usr/lib/armbian/armbian-kgdboc"

	cat > "${package_directory}/usr/lib/systemd/system/armbian-kgdboc.service" <<- 'KGDBOC_UNIT'
		[Unit]
		Description=Attach KGDB/KDB to the serial console
		ConditionPathExists=/sys/module/kgdboc/parameters/kgdboc
		DefaultDependencies=no
		After=systemd-modules-load.service
		Before=sysinit.target

		[Service]
		Type=oneshot
		ExecStart=/usr/lib/armbian/armbian-kgdboc

		[Install]
		WantedBy=sysinit.target
	KGDBOC_UNIT
	chmod 644 "${package_directory}/usr/lib/sysctl.d/60-armbian-sysrq.conf" "${package_directory}/usr/lib/systemd/system/armbian-kgdboc.service"
	ln -sf ../armbian-kgdboc.service "${package_directory}/usr/lib/systemd/system/sysinit.target.wants/armbian-kgdboc.service"

	# Apply both settings at once on a running system; in an image chroot they apply at boot.
	# sysctl --system applies every sysctl.d file, so an /etc/sysctl.d override still wins.
	cat > "${package_DEBIAN_dir}/postinst" <<- 'POSTINST'
		#!/bin/sh
		set -e
		if [ "$1" = configure ] && [ -d /run/systemd/system ]; then
			sysctl -q --system || true
			/usr/lib/armbian/armbian-kgdboc || true
		fi
	POSTINST
	# On removal the remaining sysctl.d files restore kernel.sysrq at once.
	# KGDB stays attached to the console until reboot.
	cat > "${package_DEBIAN_dir}/postrm" <<- 'POSTRM'
		#!/bin/sh
		set -e
		if [ "$1" = remove ] && [ -d /run/systemd/system ]; then
			sysctl -q --system || true
		fi
	POSTRM
	chmod 755 "${package_DEBIAN_dir}/postinst" "${package_DEBIAN_dir}/postrm"

	cat <<- CONTROL_FILE > "${package_DEBIAN_dir}/control"
		Version: ${artifact_version}
		Maintainer: ${MAINTAINER} <${MAINTAINERMAIL}>
		Section: admin
		Package: ${package_name}
		Architecture: ${ARCH}
		Priority: optional
		Description: Armbian serial console debug kit
		 Sets kernel.sysrq for SysRq over the serial console (SYSRQ_SERIAL_DEFAULT=${mode})
		 and attaches KGDB/KDB to the serial console at boot when the kernel has KGDB.
	CONTROL_FILE
}

function post_install_kernel_debs__sysrq_serial_trigger() {
	_sysrq_serial_trigger_package_active || return 0
	# No kernel artifact, so no package: e.g. UEFI images with BRANCH=ddk.
	if [[ "${KERNELSOURCE}" == "none" ]]; then
		display_alert "${EXTENSION}: not installing the serial debug kit" "KERNELSOURCE=none" "warn"
		return 0
	fi
	display_alert "${EXTENSION}: installing the serial debug kit into the image" "armbian-serial-debug" "info"
	install_artifact_deb_chroot "armbian-serial-debug"
}
