#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

# @description Builds `linux-image-<BRANCH>-<LINUXFAMILY>-dbg` with the unstripped vmlinux, for crash, drgn and gdb on kdump vmcores and, except on 32-bit ARM, the live kernel. With `KERNEL_DBG_MODULES` (`all`, or module names such as `dwmac_meson stmmac`) also `linux-modules-<BRANCH>-<LINUXFAMILY>-dbg` with debug info of those modules. Each debug package installs only next to the exact kernel build it came from.

# Usage: ENABLE_EXTENSIONS="kernel-dbg-package" [KERNEL_DBG_MODULES="all" | "mod1 mod2"]
#
# The debug packages pair with their linux-image by artifact_version.
# linux-image provides linux-image-<BRANCH>-<LINUXFAMILY>-build at that version.
# The debug packages depend on it. Reversioning rewrites only the Version: field.
# Some inputs move symbol addresses and leave the sources unchanged.
# The version hashes them too: compiler, linker, pahole, KERNEL_EXTRA_CFLAGS, make-time hooks.
#
# The extension enables PROC_KCORE, DEBUG_KERNEL and KALLSYMS_ALL in the kernel.
# It does not enable kexec or CRASH_DUMP, and kdump needs them to save a vmcore.
# 32-bit ARM kernels have no /proc/kcore, so the tools cannot read the live kernel there.

# The _T part names the toolchain in the version.
enable_extension "kernel-version-toolchain"

# A DTB-only build never links vmlinux.
function kernel_dbg_package_is_active() {
	[[ "${KERNEL_DTB_ONLY:-"no"}" != "yes" ]]
}

function extension_prepare_config__kernel_dbg_package() {
	if ! kernel_dbg_package_is_active; then
		display_alert "${EXTENSION}: no debug packages" "KERNEL_DTB_ONLY=yes never links vmlinux" "warn"
		return 0
	fi
	display_alert "${EXTENSION}: packaging debug info" "linux-image-${BRANCH}-${LINUXFAMILY}-dbg${KERNEL_DBG_MODULES:+, modules: ${KERNEL_DBG_MODULES}}" "info"
}

function custom_kernel_config__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	# We reject the conflict and do not override it: KERNEL_BTF=no turns off the debug info we ship.
	if [[ "${KERNEL_BTF}" == "no" ]]; then
		exit_with_error "${EXTENSION}: KERNEL_BTF=no conflicts with the debug packages" "KERNEL_BTF=no removes the debug info they ship. Keep only one of them."
	fi
	opts_y+=("PROC_KCORE") # crash/drgn read /proc/kcore to inspect a running kernel, not just a dump
	# With kexec_load, arm64 kexec-tools reads the vmcore page_offset from the _text symbol.
	# _text lies before _stext, and only KALLSYMS_ALL keeps it in kallsyms.
	# KALLSYMS_ALL depends on DEBUG_KERNEL.
	opts_y+=("DEBUG_KERNEL" "KALLSYMS_ALL")
}

# Prints what the debug version hashes besides the framework's own parts.
function kernel_dbg_package_version_inputs() {
	declare compiler_bin="${KERNEL_COMPILER}gcc"
	declare linker_bin="${KERNEL_COMPILER}ld" # CROSS_COMPILE prefix; LLVM=1 uses ld.lld instead
	if [[ "${KERNEL_COMPILER}" == "clang" ]]; then
		compiler_bin="clang"
		linker_bin="ld.lld"
	fi
	echo "KERNEL_COMPILER=${KERNEL_COMPILER}"
	# --version carries the distro package revision that -dumpfullversion drops
	echo "compiler=$("${compiler_bin}" --version 2> /dev/null | head -1 || true)"
	echo "linker=$("${linker_bin}" --version 2> /dev/null | head -1 || true)"
	# pahole generates .BTF. Its size moves the sections after it, such as .init.text and .data.
	echo "pahole=$(pahole --version 2> /dev/null || true)"
	echo "KERNEL_EXTRA_CFLAGS=${KERNEL_EXTRA_CFLAGS:-""}"
	echo "KERNEL_DBG_MODULES=${KERNEL_DBG_MODULES:-""}"
	# Make-time hooks can change compile flags.
	dump_extension_method_sources_functions kernel_make_config custom_kernel_make_params
	# Our packaging code: the framework hashes hook bodies, not the callbacks they call.
	declare -a own_functions=()
	mapfile -t own_functions < <(compgen -A function | grep -E '^kernel_dbg_package_|__kernel_dbg_package$' | LC_ALL=C sort)
	declare -f "${own_functions[@]}"
}

function artifact_kernel_version_parts__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	declare dbg_hash
	dbg_hash="$(kernel_dbg_package_version_inputs | sha256sum | cut -d' ' -f1)"
	# shellcheck disable=SC2034 # artifact_version_parts is artifact_kernel_prepare_version()'s
	artifact_version_parts["DBG"]="${dbg_hash:0:4}"
	artifact_version_part_order+=("0095-DBG")
}

# The reducer must see the same inputs, or it merges dbg targets that differ only in them.
# shellcheck disable=SC2034 # artifact_input_variables is dump_artifact_config()'s
function artifact_kernel_input_variables__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	artifact_input_variables[KERNEL_DBG_PACKAGE]="yes"
	artifact_input_variables[KERNEL_COMPILER]="${KERNEL_COMPILER}"
	artifact_input_variables[KERNEL_EXTRA_CFLAGS]="${KERNEL_EXTRA_CFLAGS:-""}"
	artifact_input_variables[KERNEL_DBG_MODULES]="${KERNEL_DBG_MODULES:-""}"
	artifact_input_variables[KERNEL_DBG_MAKE_HOOKS_HASH]="$(dump_extension_method_sources_functions kernel_make_config custom_kernel_make_params | sha256sum | cut -d' ' -f1)"
}

function artifact_kernel_extra_packages__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	# Debian-style names: the name of the complemented package plus "-dbg".
	# shellcheck disable=SC2034 # artifact_map_packages is obtain_complete_artifact()'s
	artifact_map_packages+=(["linux-dbg"]="linux-image-${BRANCH}-${LINUXFAMILY}-dbg")
	# a separate package: KERNEL_DBG_MODULES=all needs gigabytes
	if [[ -n "${KERNEL_DBG_MODULES:-}" ]]; then
		artifact_map_packages+=(["linux-modules-dbg"]="linux-modules-${BRANCH}-${LINUXFAMILY}-dbg")
	fi
	return 0
}

function pre_package_kernel_image__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	declare saved_cwd="${PWD}" # create_kernel_deb() ends up in ${SRC}
	# shellcheck disable=SC2154 # debs_target_dir is prepare_kernel_packaging_debs()'s
	create_kernel_deb "linux-image-${BRANCH}-${LINUXFAMILY}-dbg" "${debs_target_dir}" kernel_dbg_package_callback_image "linux-dbg"
	if [[ -n "${KERNEL_DBG_MODULES:-}" ]]; then
		create_kernel_deb "linux-modules-${BRANCH}-${LINUXFAMILY}-dbg" "${debs_target_dir}" kernel_dbg_package_callback_modules "linux-modules-dbg"
	fi
	cd "${saved_cwd}" || exit_with_error "${EXTENSION}: can't cd back" "${saved_cwd}"
	return 0
}

# linux-image provides the versioned "-build" package the debug packages depend on.
# This image replaces the image that a debug package of another build pins.
# Breaks makes apt remove such a debug package and makes dpkg -i refuse the image.
# shellcheck disable=SC2154 # artifact_deb_id and package_DEBIAN_dir are create_kernel_deb()'s
function post_kernel_deb_callback__kernel_dbg_package() {
	kernel_dbg_package_is_active || return 0
	[[ "${artifact_deb_id}" == "linux-image" ]] || return 0
	declare control="${package_DEBIAN_dir}/control"
	declare build_pkg="linux-image-${BRANCH}-${LINUXFAMILY}-build"
	declare dbg_build_pkg="linux-image-${BRANCH}-${LINUXFAMILY}-dbg-build"
	grep -q '^Provides:' "${control}" || exit_with_error "${EXTENSION}: no Provides: in linux-image control" "${control}"
	grep -q '^Breaks:' "${control}" && exit_with_error "${EXTENSION}: linux-image control already has Breaks:" "${control}"
	sed -i \
		-e "/^Provides:/ s/\$/, ${build_pkg} (= ${artifact_version})/" \
		-e "/^Provides:/ a Breaks: ${dbg_build_pkg} (<< ${artifact_version}), ${dbg_build_pkg} (>> ${artifact_version})" \
		"${control}"
}

# shellcheck disable=SC2154 # package_directory, package_DEBIAN_dir, package_name are create_kernel_deb()'s
function kernel_dbg_package_callback_image() {
	display_alert "linux-dbg packaging" "${package_directory}" "debug"

	[[ -f "${kernel_work_dir}/vmlinux" ]] || exit_with_error "${EXTENSION}: vmlinux not found in '${kernel_work_dir}'"

	# Last check after the final .config: any hook can still turn debug info off.
	if ! is_enabled CONFIG_DEBUG_INFO; then
		exit_with_error "${EXTENSION}: kernel built without CONFIG_DEBUG_INFO" "vmlinux carries no DWARF, so crash, drgn and gdb cannot use it. Look for a config hook or a KERNEL_CONFIGURE=yes session that turns DEBUG_INFO off."
	fi
	if is_enabled CONFIG_DEBUG_INFO_SPLIT; then
		exit_with_error "${EXTENSION}: CONFIG_DEBUG_INFO_SPLIT is not supported" "The DWARF lives in .dwo sidecar files, and the package does not ship them. Rebuild with CONFIG_DEBUG_INFO_SPLIT=n."
	fi
	if is_enabled CONFIG_DEBUG_INFO_REDUCED; then
		exit_with_error "${EXTENSION}: CONFIG_DEBUG_INFO_REDUCED is not supported" "vmlinux lacks most structure types, and crash and drgn need them. Rebuild with CONFIG_DEBUG_INFO_REDUCED=n."
	fi

	# CONFIG_DEBUG_INFO=y records only the intent.
	# KERNEL_EXTRA_CFLAGS or a make-params hook can pass -g0 through KCFLAGS.
	# Then vmlinux has no debug sections, so we ask the ELF itself.
	# We capture the output and do not pipe it into grep -q.
	# grep -q exits on the first match, and the SIGPIPE fails the pipeline.
	declare vmlinux_sections=""
	vmlinux_sections="$(readelf -S "${kernel_work_dir}/vmlinux" 2> /dev/null || true)"
	if [[ -z "${vmlinux_sections}" ]]; then
		display_alert "Could not read vmlinux section headers" "readelf unavailable; skipping .debug_info verification" "wrn"
	elif [[ "${vmlinux_sections}" != *".debug_info"* ]]; then
		exit_with_error "${EXTENSION}: vmlinux has no .debug_info section" "CONFIG_DEBUG_INFO=y is set, but the compiler emitted no debug sections. Check KERNEL_EXTRA_CFLAGS and the kernel_make_config and custom_kernel_make_params hooks for -g0."
	fi

	# /usr/lib/debug/lib/modules/<ver>/vmlinux is the standard search path of crash, drgn and gdb
	declare vmlinux_debug_dir="${package_directory}/usr/lib/debug/lib/modules/${kernel_version_family}"
	mkdir -p "${vmlinux_debug_dir}"
	run_host_command_logged cp -v "${kernel_work_dir}/vmlinux" "${vmlinux_debug_dir}/vmlinux"

	# The "-build" dependency pins these symbols to the exact kernel build.
	# The "-dbg-build" provide lets linux-modules-dbg pin this exact vmlinux.
	cat <<- CONTROL_FILE > "${package_DEBIAN_dir}/control"
		Version: ${artifact_version}
		Maintainer: ${MAINTAINER} <${MAINTAINERMAIL}>
		Section: debug
		Package: ${package_name}
		Architecture: ${ARCH}
		Priority: optional
		Depends: linux-image-${BRANCH}-${LINUXFAMILY}, linux-image-${BRANCH}-${LINUXFAMILY}-build (= ${artifact_version})
		Provides: linux-image-dbg, linux-image-armbian-dbg, linux-image-${BRANCH}-${LINUXFAMILY}-dbg-build (= ${artifact_version})
		Description: Armbian Linux ${BRANCH} debug symbols (vmlinux) ${kernel_version_family}
		 This package contains the unstripped vmlinux for ${kernel_version_family}.
		 crash, drgn and gdb use it to analyze kdump vmcores and /proc/kcore.
		 ${artifact_version_reason:-"${kernel_version_family}"}
	CONTROL_FILE
}

# KERNEL_DBG_MODULES picks the modules whose debug info this package ships.
# "all" selects every in-tree module.
# A list of module names selects only those modules, for example "dwmac_meson stmmac".
# We take the list from the installed modules, so the debug copies match the image package.
# shellcheck disable=SC2154 # package_directory, package_DEBIAN_dir, package_name are create_kernel_deb()'s
function kernel_dbg_package_callback_modules() {
	display_alert "linux-modules-dbg packaging" "${package_directory}" "debug"

	# same layout as vmlinux in the -dbg package: the search path of crash, drgn and gdb
	declare debug_dir="${package_directory}/usr/lib/debug/lib/modules/${kernel_version_family}"
	declare -a requested=()
	read -r -a requested <<< "${KERNEL_DBG_MODULES}"

	# Module names use "-" and "_" interchangeably. A call trace prints the "_" form.
	declare -A wanted=() found=()
	declare name
	for name in "${requested[@]}"; do
		wanted["${name//-/_}"]=1
	done

	# Debug sections only, zlib-compressed: about a third smaller than whole modules.
	# zlib, not zstd: the gdb inside crash reads zstd sections only when its build includes libzstd.
	declare objcopy_bin="${KERNEL_COMPILER}objcopy"
	[[ "${KERNEL_COMPILER}" == "clang" ]] && objcopy_bin="llvm-objcopy"

	# TODO: we skip modules outside kernel/, e.g. pvrsrvkm.ko in extra/ on sun60iw2,
	# because nothing keeps their unstripped copies for us.
	declare installed_dir="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}/lib/modules/${kernel_version_family}"
	declare installed rel base
	while IFS= read -r -d '' installed; do
		rel="${installed#"${installed_dir}/"}"
		rel="${rel%.ko*}.ko" # a compressed module keeps its .ko name in the build tree
		base="${rel##*/}"
		base="${base%.ko}"
		base="${base//-/_}"
		[[ -n "${wanted[all]:-}" || -n "${wanted[${base}]:-}" ]] || continue
		[[ -f "${kernel_work_dir}/${rel#kernel/}" ]] || exit_with_error "${EXTENSION}: no unstripped '${rel#kernel/}' in '${kernel_work_dir}'"
		mkdir -p "${debug_dir}/${rel%/*}"
		"${objcopy_bin}" --only-keep-debug --compress-debug-sections=zlib "${kernel_work_dir}/${rel#kernel/}" "${debug_dir}/${rel}"
		found["${base}"]=1
	done < <(find "${installed_dir}/kernel" -name '*.ko*' -print0)

	for name in "${!wanted[@]}"; do
		[[ "${name}" == "all" || -n "${found[${name}]:-}" ]] || display_alert "${EXTENSION}: skipping module '${name}'" "not an in-tree module of this build" "wrn"
	done

	if [[ ${#found[@]} -eq 0 ]]; then
		display_alert "linux-modules-dbg: no module matches, the package is empty" "KERNEL_DBG_MODULES=${KERNEL_DBG_MODULES}" "wrn"
	else
		display_alert "linux-modules-dbg: module debug info" "${#found[@]} modules, $(du -sh "${debug_dir}/kernel" | cut -f1)" "info"
	fi

	# crash, drgn and gdb need the vmlinux from the -dbg package next to these modules.
	# The "-dbg-build" and "-build" dependencies pin both to the exact build.
	cat <<- CONTROL_FILE > "${package_DEBIAN_dir}/control"
		Version: ${artifact_version}
		Maintainer: ${MAINTAINER} <${MAINTAINERMAIL}>
		Section: debug
		Package: ${package_name}
		Architecture: ${ARCH}
		Priority: optional
		Depends: linux-image-${BRANCH}-${LINUXFAMILY}-dbg-build (= ${artifact_version}), linux-image-${BRANCH}-${LINUXFAMILY}-build (= ${artifact_version})
		Description: Armbian Linux ${BRANCH} debug symbols (modules) ${kernel_version_family}
		 This package contains debug info of kernel modules for ${kernel_version_family}:
		 ${KERNEL_DBG_MODULES}
		 crash, drgn and gdb use them together with vmlinux from the -dbg package.
		 ${artifact_version_reason:-"${kernel_version_family}"}
	CONTROL_FILE
}
