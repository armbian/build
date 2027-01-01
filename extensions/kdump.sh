#!/usr/bin/env bash
# @description Makes kdump work out of the box. Builds the kernel with kexec and crash dump support. Installs `kdump-tools`, `kexec-tools` and `makedumpfile`. Reserves memory with `crashkernel=` in `armbianEnv.txt`. Configures kdump-tools to save a compressed vmcore in `/var/crash` on a panic. Keeps the console output before a watchdog reset in RAM (ramoops). The panic log goes into the dump.

#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Igor Velkov
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#
# Enable with: ENABLE_EXTENSIONS="kdump"
#
# Variables:
#   KDUMP_CRASHKERNEL   Memory to reserve for the crash kernel, in kernel
#                       crashkernel= syntax. Default: 1G-2G:256M,2G-:512M
#   KDUMP_RAMOOPS       yes: keep the kernel log in 2 MiB of RAM, reserved with
#                       reserve_mem=. Read it in /var/lib/systemd/pstore after
#                       the next boot. Default: yes
#   KDUMP_COMPRESS      yes: compress the dump. On an ODROID-HC4 that makes it
#                       4 times smaller and a few seconds slower. Default: yes
#   KDUMP_MAKEDUMPFILE  snapshot: if the distribution's makedumpfile is older
#                       than 1.8.0, install Debian's 1.8.0-1 package from
#                       snapshot.debian.org, checked by sha256.
#                       distro: keep the distribution's one. Default: snapshot
#
# Only boards that boot through armbianEnv.txt get crashkernel= and the kernel
# arguments below automatically. Elsewhere, add them to the kernel command line
# by hand.
#
# panic=10 reboots the board if a panic finds no crash kernel loaded. It also
# keeps a panic out of kgdb. SysRq g still enters the debugger.
#
# nmi_watchdog=panic turns a hard lockup, a CPU stuck with interrupts off, into
# a panic, so it leaves a dump. The kernel needs CONFIG_HARDLOCKUP_DETECTOR. The
# kernel-debug-tiers extension enables it.
#
# ramoops keeps the console output in RAM. The record survives a watchdog reset
# of a hung board, which writes no dump. The record holds just what passes the
# console loglevel: next to nothing at loglevel=1. On a panic, the crash kernel
# starts before pstore writes its record. The panic log is in the dump instead.
#
# kdump-tools builds the crash kernel command line on the board each time it
# loads the crash kernel. It starts from the running command line. It drops the
# arguments that a crash kernel must not repeat, such as crashkernel=, ramoops,
# kgdboc= and splash. Then it adds a single CPU, a serial earlycon and no CMA.
#
# Limits:
# - On boards with the PMIC on a slow bus (RK8xx over I2C), the panicking
#   kernel can hang before kexec. See the "genirq/kexec" patch on LKML.
# - After a PCIe link failure the panicking kernel may hang while it masks the
#   root port's MSI.
# - A hardware watchdog keeps counting; the crash kernel has to start before it
#   fires.
# - makedumpfile 1.7.6 from Debian 13 finds no free pages on Linux 7.3: with
#   KDUMP_MAKEDUMPFILE=distro an ODROID-HC4 writes a 2.8 GB dump in 280 s.
# - The default KDUMP_CRASHKERNEL reserves nothing below 1 GiB of RAM. On such
#   a board, kdump-tools loads no crash kernel.
# - ramoops needs reserve_mem=, which Linux has from 6.11 on.
# - Not on armhf: Debian's kdump-config takes the running kernel as the crash
#   kernel only with CONFIG_RELOCATABLE=y. 32-bit ARM has no such option.
# - Not on bookworm: the kernel hook of its kdump-tools 1.8.1 runs mkinitramfs
#   in the build chroot with no chroot check. Trixie's 1.10.7 skips it there.

function extension_prepare_config__kdump() {
	case "${ARCH}" in
		arm64 | amd64) ;;
		armhf) exit_with_error "${EXTENSION}: not supported on armhf" "Debian's kdump-config needs CONFIG_RELOCATABLE, which 32-bit ARM has not" ;;
		*) exit_with_error "${EXTENSION}: Debian has no kdump-tools package for ${ARCH}" "${BOARD}" ;;
	esac
	if [[ "${RELEASE}" == "bookworm" ]]; then
		exit_with_error "${EXTENSION}: not supported on bookworm" "the kernel hook of its kdump-tools 1.8.1 runs mkinitramfs in the build chroot and fails the build on an error"
	fi
	declare -g KDUMP_CRASHKERNEL="${KDUMP_CRASHKERNEL:-1G-2G:256M,2G-:512M}"
	if [[ -z "${KDUMP_CRASHKERNEL}" || "${KDUMP_CRASHKERNEL}" =~ [[:space:]] ]]; then
		exit_with_error "${EXTENSION}: KDUMP_CRASHKERNEL must be a single crashkernel= value" "'${KDUMP_CRASHKERNEL}'"
	fi
	declare -g KDUMP_RAMOOPS="${KDUMP_RAMOOPS:-yes}"
	if [[ "${KDUMP_RAMOOPS}" == "yes" ]] && ! linux-version compare "${KERNEL_MAJOR_MINOR}" ge 6.11; then
		display_alert "${EXTENSION}: no ramoops" "kernel ${KERNEL_MAJOR_MINOR} has no reserve_mem=, it came in 6.11" "wrn"
		KDUMP_RAMOOPS="no"
	fi
	# With panic=0, a kernel with kgdb on the console stops in the debugger before kexec.
	declare -g KDUMP_KERNEL_ARGS="crashkernel=${KDUMP_CRASHKERNEL} panic=10 nmi_watchdog=panic"
	case "${KDUMP_RAMOOPS}" in
		yes) KDUMP_KERNEL_ARGS+=" reserve_mem=2M:4096:ramoops ramoops.mem_name=ramoops ramoops.console_size=1048576 ramoops.record_size=131072" ;;
		no) ;;
		*) exit_with_error "${EXTENSION}: KDUMP_RAMOOPS must be yes or no" "'${KDUMP_RAMOOPS}'" ;;
	esac
	declare -g KDUMP_COMPRESS="${KDUMP_COMPRESS:-yes}"
	case "${KDUMP_COMPRESS}" in
		yes | no) ;;
		*) exit_with_error "${EXTENSION}: KDUMP_COMPRESS must be yes or no" "'${KDUMP_COMPRESS}'" ;;
	esac
	declare -g KDUMP_MAKEDUMPFILE="${KDUMP_MAKEDUMPFILE:-snapshot}"
	case "${KDUMP_MAKEDUMPFILE}" in
		snapshot | distro) ;;
		*) exit_with_error "${EXTENSION}: KDUMP_MAKEDUMPFILE must be snapshot or distro" "'${KDUMP_MAKEDUMPFILE}'" ;;
	esac
	if [[ "${SRC_EXTLINUX}" == "yes" ]]; then
		display_alert "${EXTENSION}: extlinux boot" "add '${KDUMP_KERNEL_ARGS}' to the kernel command line by hand" "wrn"
	fi
	add_packages_to_image kdump-tools kexec-tools makedumpfile
	if [[ "${LINUXFAMILY}" == "meson64" ]]; then
		add_packages_to_image device-tree-compiler # fdtput for the SM1 crash device tree
	fi
	display_alert "${EXTENSION}: kernel command line" "${KDUMP_KERNEL_ARGS}" "info"
}

function custom_kernel_config__kdump() {
	# kexec-tools reads PHYS_OFFSET and _text from /proc/kcore and /proc/kallsyms
	# to build the vmcore header.
	opts_y+=("KEXEC" "KEXEC_FILE" "CRASH_DUMP" "PROC_VMCORE" "PROC_KCORE" "KALLSYMS_ALL")
	# kdump-config loads the running kernel as the crash kernel only if it is relocatable.
	opts_y+=("RELOCATABLE")
	# Build these regardless of KDUMP_RAMOOPS. The kernel artifact must not depend on it.
	# Without a device tree node, nothing loads a ramoops module.
	opts_y+=("PSTORE" "PSTORE_RAM" "PSTORE_CONSOLE")
	display_alert "${EXTENSION}: kernel" "kexec, crash dump, /proc/vmcore, ramoops" "info"
}

function image_specific_armbian_env_ready__kdump_kernel_args() {
	declare env_file="${SDCARD}/boot/armbianEnv.txt"
	# U-Boot keeps the last extraargs= line only, so extend the existing one.
	if grep -q '^extraargs=' "${env_file}"; then
		sed -i "s|^extraargs=.*|& ${KDUMP_KERNEL_ARGS}|" "${env_file}"
	else
		echo "extraargs=${KDUMP_KERNEL_ARGS}" >> "${env_file}"
	fi
	display_alert "${EXTENSION}: armbianEnv.txt" "$(grep '^extraargs=' "${env_file}")" "info"
}

function post_customize_image__kdump_tools_config() {
	display_alert "${EXTENSION}: configuring kdump-tools" "${BOARD}" "info"
	mkdir -p "${SDCARD}/usr/lib/armbian" "${SDCARD}/etc/systemd/system/kdump-tools-dump.service.d"

	cat <<- 'EOF' > "${SDCARD}/usr/lib/armbian/kdump-cmdline"
		#!/bin/sh
		# Print the running kernel command line without what a crash kernel must not repeat.
		for arg in $(cat /proc/cmdline); do
			case "${arg}" in
				crashkernel=* | hugepages=* | hugepagesz=* | abm=* | crash_kexec_post_notifiers | reserve_mem=* | ramoops.* | kgdboc=* | kgdbwait | memtest=* | splash | splash=* | quiet | console=tty[0-9]*) ;;
				*) printf '%s ' "${arg}" ;;
			esac
		done
	EOF

	cat <<- 'EOF' > "${SDCARD}/usr/lib/armbian/kdump-kexec-args"
		#!/bin/sh
		# SM1 device trees number the cores 0-3, but the hardware reports MPIDR 0x000-0x300.
		# A crash kernel started on core 1-3 does not find its own CPU node.
		tr '\0' '\n' < /proc/device-tree/compatible 2> /dev/null | grep -qx 'amlogic,sm1' || exit 0
		dtb=/var/lib/kdump/crash.dtb
		cp /sys/firmware/fdt "${dtb}" || exit 0
		for n in 1 2 3; do
			fdtput -t x "${dtb}" "/cpus/cpu@${n}" reg 0 "${n}00" || exit 0
		done
		# kexec_file_load ignores --dtb; force kexec_load.
		echo "-c --dtb=${dtb}"
	EOF
	cat <<- 'EOF' > "${SDCARD}/usr/lib/armbian/kdump-save"
		#!/bin/sh
		# Save the dump, then reboot with SysRq b: it reboots at once, without systemd and device shutdown.
		# If saving hangs, reboot after 10 minutes anyway.
		[ -s /proc/vmcore ] || exit 0
		(sleep 600 && echo b > /proc/sysrq-trigger) &
		/usr/sbin/kdump-config savecore
		sync
		echo b > /proc/sysrq-trigger
	EOF
	chmod 755 "${SDCARD}/usr/lib/armbian/kdump-cmdline" "${SDCARD}/usr/lib/armbian/kdump-kexec-args" "${SDCARD}/usr/lib/armbian/kdump-save"

	declare kdump_append="reset_devices systemd.unit=kdump-tools-dump.service nr_cpus=1 earlycon cma=0 loglevel=7 panic=10"
	# Debian adds irqpoll everywhere except arm64. We leave out its usbcore.nousb.
	# A crash kernel without USB cannot write the dump to a root file system on USB.
	if [[ "${ARCH}" != "arm64" ]]; then
		kdump_append+=" irqpoll"
	fi

	cat <<- 'EOF' >> "${SDCARD}/etc/default/kdump-tools"

		# Armbian kdump extension
		USE_KDUMP=1
		KDUMP_COREDIR="/var/crash"
		KDUMP_CMDLINE="$(/usr/lib/armbian/kdump-cmdline)"
		KDUMP_KEXEC_ARGS="$(/usr/lib/armbian/kdump-kexec-args)"
	EOF
	declare makedump_args="-d 31"
	if [[ "${KDUMP_COMPRESS}" == "yes" ]]; then
		makedump_args="-c ${makedump_args}"
	fi
	echo "MAKEDUMP_ARGS=\"${makedump_args}\"" >> "${SDCARD}/etc/default/kdump-tools"
	echo "KDUMP_CMDLINE_APPEND=\"${kdump_append}\"" >> "${SDCARD}/etc/default/kdump-tools"

	cat <<- 'EOF' > "${SDCARD}/etc/systemd/system/kdump-tools-dump.service.d/armbian.conf"
		[Service]
		ExecStart=
		ExecStart=/usr/lib/armbian/kdump-save
		TimeoutStartSec=infinity
	EOF

	if [[ "${KDUMP_RAMOOPS}" == "yes" ]]; then
		# systemd-pstore saves the console record under the same name every time.
		# Add a date to the previous record, so the next boot keeps it.
		mkdir -p "${SDCARD}/etc/systemd/system/systemd-pstore.service.d"
		cat <<- 'EOF' > "${SDCARD}/etc/systemd/system/systemd-pstore.service.d/armbian-kdump.conf"
			[Service]
			ExecStartPre=/bin/sh -c 'for f in /var/lib/systemd/pstore/console-ramoops-[0-9]; do [ -f "$$f" ] && mv "$$f" "$$f.$$(date -r "$$f" +%%Y%%m%%d-%%H%%M%%S)"; done; true'
		EOF
	fi

	chroot_sdcard systemctl enable kdump-tools.service
}

function post_customize_image__kdump_makedumpfile() {
	[[ "${KDUMP_MAKEDUMPFILE}" == "snapshot" ]] || return 0
	declare version="1:1.8.0-1" installed
	installed="$(dpkg-query --admindir="${SDCARD}/var/lib/dpkg" -W -f='${Version}' makedumpfile)"
	if dpkg --compare-versions "${installed}" ge "${version}"; then
		display_alert "${EXTENSION}: keeping the distribution's makedumpfile" "${installed}" "info"
		return 0
	fi
	# snapshot.debian.org addresses files by sha1.
	declare -A sha1=(
		[arm64]=75d778bad273370bfd894cac6b44a1b854f15868
		[amd64]=87252d3b151a22c1b4000d9882eac1666e1135ba
	)
	declare -A sha256=(
		[arm64]=71173df1544a7235706e5e5378abc15710c8b9b1c43a9e9f96c910c7badf9bd0
		[amd64]=7bda3d7993a38ce57fbd8a7576d1d431ced62ba45d48e91377084933889da0d6
	)
	declare url="https://snapshot.debian.org/file/${sha1[${ARCH}]}"
	declare deb="${SDCARD}/root/makedumpfile_1.8.0-1_${ARCH}.deb"
	display_alert "${EXTENSION}: makedumpfile ${installed} -> ${version}" "${url}" "info"
	run_host_command_logged curl --retry 3 --max-time 120 -fsSL -o "${deb}" "${url}"
	if ! echo "${sha256[${ARCH}]}  ${deb}" | sha256sum --check --status; then
		exit_with_error "${EXTENSION}: makedumpfile checksum mismatch" "${url}"
	fi
	install_deb_chroot "${deb}"
	run_host_command_logged rm -f "${deb}"
}
