#!/usr/bin/env bash
# @description Bakes cumulative kernel debug information into headless boards so serial-console facilities (Magic SysRq, KGDB, pstore) print meaningful symbols instead of raw hex. `KERNEL_DEBUG_TIER` (0-3, default 1) layers printk/lockup detection, then pstore/ramoops and full kallsyms, then KGDB/KDB over serial. Requires `DEBUG_INFO_BTF`, so `KERNEL_BTF=no` is a hard error.

#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Igor Velkov
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#
# Enable cumulative kernel debug-information tiers for headless boards that
# need to be debugged through their serial console. On its own this extension
# does nothing visible at runtime — it just bakes enough information into the
# kernel that the operator-console facilities (Magic SysRq, KGDB, pstore) and
# any tracebacks they print are actually useful rather than streams of hex
# addresses.
#
# Pair with the `sysrq-serial-trigger` extension (kconfig + sysctl + u-boot
# autoboot delay) to actually have an operator-controllable surface; that
# extension turns the facilities ON, this one makes them MEANINGFUL.
#
# Tiers are cumulative: KERNEL_DEBUG_TIER=N enables every tier ≤ N.
#
#   0  no-op (extension stays loaded, kernel side disabled — keeps the
#      extension declarable in a shared config without forcing the cost on
#      every board, e.g. when one board needs BTF=no for RAM reasons)
#   1  printk timestamps + soft/hard lockup and hung-task detection + stack guards
#      Cost: a handful of bytes per printk, a few cycles per scheduler tick.
#      No board prerequisites. Default tier. Hard lockups need kernel 6.5+.
#      On arm64 with GICv3 and kernel 6.7+, `irqchip.gicv3_pseudo_nmi=1` in
#      bootargs adds the stuck CPU's backtrace.
#   2  + pstore/ramoops (persistent dmesg through reboot) + /proc/kcore and
#      full kallsyms for kexec/kdump, crash and drgn
#      Cost: same as tier 1 plus a reserved memory region and a larger
#      kallsyms table (about 1-2 MB). Without a DT
#      `/reserved-memory/ramoops` node or `ramoops.mem_address=…` bootargs,
#      the modules load but have nowhere to write — silent no-op.
#   3  + KGDB / KDB over serial
#      Cost: same as tier 2 plus larger kernel image. KGDB needs a port.
#      The armbian-serial-debug package of `sysrq-serial-trigger` sets kgdboc
#      at boot. `kgdboc=<port>,<baud>` in bootargs also works, from early boot on.
#
# BTF requirement: from tier 1 onwards this extension needs DEBUG_INFO_BTF=y
# (Armbian's default unless KERNEL_BTF=no). Without BTF, hung-task tracebacks
# and KGDB symbol output collapse to address-only — the whole point of the
# extension is then defeated. So an explicit `KERNEL_BTF=no` (in board/family
# conf or on the build CLI) combined with KERNEL_DEBUG_TIER>=1 is treated as
# a hard error: pick one, not both.
#
# Usage — add to your userpatches config (e.g. `userpatches/config-my.conf`):
#
#     enable_extension "kernel-debug-tiers"
#     KERNEL_DEBUG_TIER=2                          # default 1 if unset
#
# Or pass on the build CLI for a one-off run:
#
#     ./compile.sh build BOARD=helios64 BRANCH=edge \
#         ENABLE_EXTENSIONS=kernel-debug-tiers KERNEL_DEBUG_TIER=3

function extension_prepare_config__kernel_debug_tiers() {
	declare tier="${KERNEL_DEBUG_TIER:-1}"
	case "${tier}" in
		0 | 1 | 2 | 3) ;;
		*) exit_with_error "${EXTENSION}: KERNEL_DEBUG_TIER must be 0, 1, 2 or 3" "got '${tier}'" ;;
	esac

	# Tier 0 is a deliberate no-op — extension declared but kernel side off.
	# Skip the BTF check so a shared config can switch BTF on/off per board.
	if [[ "${tier}" == "0" ]]; then
		display_alert "${EXTENSION}: KERNEL_DEBUG_TIER=0" "extension loaded but kernel-side debug disabled" "info"
		return 0
	fi

	# Hard-fail on conflicting BTF preference. Armbian disables BTF (and all
	# DEBUG_INFO) when KERNEL_BTF=no — that strips the very symbols this
	# extension's tracebacks rely on.
	if [[ "${KERNEL_BTF}" == "no" ]]; then
		exit_with_error \
			"${EXTENSION}: KERNEL_BTF=no conflicts with KERNEL_DEBUG_TIER=${tier}" \
			"BTF is required for hung-task tracebacks and KGDB symbol resolution; either set KERNEL_BTF=yes (or leave it unset for Armbian's default) or set KERNEL_DEBUG_TIER=0 to disable this extension's kernel side"
	fi

	# Make BTF explicit so Armbian's default-BTF-on path is unambiguous in logs
	# even when the user didn't set KERNEL_BTF themselves.
	declare -g KERNEL_BTF="${KERNEL_BTF:-yes}"
	display_alert "${EXTENSION}: KERNEL_DEBUG_TIER=${tier}" "BTF=${KERNEL_BTF}" "info"
}

# Tier 1: low-cost diagnostics. printk timestamps and PRINTK_CALLER add a few
# bytes per line; stack-end check and lockup detectors cost a few cycles per
# scheduler tick. Cheap enough to ship on a headless server with serial debug.
function custom_kernel_config__kernel_debug_tier1() {
	if [[ "${KERNEL_DEBUG_TIER:-1}" -lt 1 ]]; then
		return 0
	fi
	# DEBUG_KERNEL is only a menu gate, but the lockup/hung-task detectors,
	# SCHED_STACK_END_CHECK and KALLSYMS_ALL all depend on it. Most family
	# configs get it selected via EXPERT=y; the few that don't (e.g.
	# mvebu-legacy) would otherwise have every option below silently dropped.
	opts_y+=(
		"DEBUG_KERNEL"
		"PRINTK_TIME"
		"PRINTK_CALLER"
		"DETECT_HUNG_TASK"
		"SOFTLOCKUP_DETECTOR"
		"SCHED_STACK_END_CHECK"
	)
	# Default is 120s upstream; explicit so the value shows up in .config.
	opts_val["DEFAULT_HUNG_TASK_TIMEOUT"]="120"
	# Before 6.5 arm64 has no hard-lockup backend and olddefconfig drops the option.
	declare lockups="soft lockup"
	if linux-version compare "${KERNEL_MAJOR_MINOR}" ge 6.5; then
		lockups="soft/hard lockup"
		opts_y+=("HARDLOCKUP_DETECTOR")
		# On arm64 the perf detector fires only with pseudo-NMI active; prefer the buddy detector.
		# The stuck CPU's backtrace still needs an NMI: GICv3, irqchip.gicv3_pseudo_nmi=1, 6.7+.
		if [[ "${ARCH}" == "arm64" ]]; then
			opts_y+=("HARDLOCKUP_DETECTOR_PREFER_BUDDY" "ARM64_PSEUDO_NMI")
		fi
	fi
	display_alert "${EXTENSION}: tier 1" "printk timestamps + ${lockups} and hung-task detection" "info"
}

# Tier 2: pstore/ramoops — kernel writes its last printk before crash to a
# reserved memory region; userspace reads /sys/fs/pstore/dmesg-ramoops-0
# after the reboot. Catch: needs a memory region reserved either via
# `/reserved-memory/ramoops { ... }` in the device tree, or via bootargs
# `ramoops.mem_address=<phys> ramoops.mem_size=0x100000 ramoops.console_size=0x40000`.
# Without that the modules load but have nowhere to write — silent no-op.
function custom_kernel_config__kernel_debug_tier2_pstore() {
	if [[ "${KERNEL_DEBUG_TIER:-1}" -lt 2 ]]; then
		return 0
	fi
	display_alert "${EXTENSION}: tier 2 (pstore/ramoops)" "needs DT or bootarg reservation, otherwise no-op" "info"
	opts_y+=("PSTORE" "PSTORE_CONSOLE" "PSTORE_RAM" "PSTORE_DEFLATE_COMPRESS")
	# Post-mortem tooling: kexec-tools loads the crash kernel using the
	# VMCOREINFO note in /proc/kcore (PHYS_OFFSET, VA_BITS) and the _text
	# symbol from /proc/kallsyms (page_offset). Without PROC_KCORE it falls
	# back to /proc/iomem; without KALLSYMS_ALL arm64 kallsyms only covers
	# [_stext,_etext] and _text is missing, so the vmcore ELF header is
	# built with page_offset=0. crash/drgn on a live kernel need /proc/kcore
	# and full symbol coverage as well.
	opts_y+=("PROC_KCORE" "KALLSYMS_ALL")
}

# Tier 3: KGDB/KDB over the serial console. SysRq+g drops into the KDB shell
# on the same line as the kernel printk — `bt`, `dmesg`, `lsmod`, `dis`,
# watchpoints. The dispatcher needs kgdboc. The armbian-serial-debug package
# of `sysrq-serial-trigger` sets it from console= at boot. Bootargs such as
# `kgdboc=ttyS2,1500000` (Helios64) override it and also cover early boot.
function custom_kernel_config__kernel_debug_tier3_kgdb() {
	if [[ "${KERNEL_DEBUG_TIER:-1}" -lt 3 ]]; then
		return 0
	fi
	display_alert "${EXTENSION}: tier 3 (KGDB)" "kgdboc: armbian-serial-debug (sysrq-serial-trigger) or bootargs" "info"
	opts_y+=(
		"KGDB"
		"KGDB_SERIAL_CONSOLE"
		"KGDB_KDB"
		"KGDB_LOW_LEVEL_TRAP"
	)
	# 0xFF = enable every KDB command (memory peek, register inspect, single
	# step, etc.). On a locked-down production box this can be masked down —
	# bits are documented in Documentation/dev-tools/kgdb.rst.
	# shellcheck disable=SC2034 # opts_val is read by armbian_kernel_config_apply_opts_from_arrays
	opts_val["KDB_DEFAULT_ENABLE"]="0xFF"
}
