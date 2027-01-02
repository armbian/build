#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

function prepare_kernel_config_core_or_userpatches() {
	# LINUXCONFIG is set or exit_with_error
	[[ -z "${LINUXCONFIG}" ]] && exit_with_error "LINUXCONFIG not set: '${LINUXCONFIG}'"

	if [[ -f $USERPATCHES_PATH/$LINUXCONFIG.config ]]; then
		display_alert "Using kernel config provided by user" "userpatches/$LINUXCONFIG.config" "info"
		kernel_config_source_filename="${USERPATCHES_PATH}/${LINUXCONFIG}.config"
	elif [[ -f "${USERPATCHES_PATH}/config/kernel/${LINUXCONFIG}.config" ]]; then
		display_alert "Using kernel config provided by user in config/kernel folder" "config/kernel/${LINUXCONFIG}.config" "info"
		kernel_config_source_filename="${USERPATCHES_PATH}/config/kernel/${LINUXCONFIG}.config"
	else
		display_alert "Using kernel config file" "config/kernel/$LINUXCONFIG.config" "info"
		kernel_config_source_filename="${SRC}/config/kernel/${LINUXCONFIG}.config"
	fi
}

function kernel_config() {
	# check $kernel_work_dir is set and exists, or bail
	[[ -z "${kernel_work_dir}" ]] && exit_with_error "kernel_work_dir is not set"
	[[ ! -d "${kernel_work_dir}" ]] && exit_with_error "kernel_work_dir does not exist: ${kernel_work_dir}"
	declare previous_config_filename=".config.armbian.previous"
	declare kernel_config_source_filename="" # which actual .config was used?

	LOG_SECTION="kernel_config_initialize" do_with_logging do_with_hooks kernel_config_initialize

	if [[ "${KERNEL_CONFIGURE}" == "yes" ]]; then
		# Start interactive config menu unless running rewrite-kernel-config
		if [[ "${ARMBIAN_COMMAND}" != "rewrite-kernel-config" ]]; then
			# This piece is interactive, no logging
			display_alert "Starting (interactive) kernel ${KERNEL_MENUCONFIG:-menuconfig}" "${LINUXCONFIG}" "debug"
			run_kernel_make_dialog "${KERNEL_MENUCONFIG:-menuconfig}"
		fi

		# Export, but log about it too.
		LOG_SECTION="kernel_config_export" do_with_logging do_with_hooks kernel_config_export
	fi

	LOG_SECTION="kernel_config_finalize" do_with_logging do_with_hooks kernel_config_finalize
}

function kernel_config_initialize() {
	display_alert "Configuring kernel" "${LINUXCONFIG}" "info"
	cd "${kernel_work_dir}" || exit_with_error "kernel_work_dir does not exist: ${kernel_work_dir}"

	# If a `.config` already exists (from previous build), store it, preserving date.
	# We will compare the result of the new configuration to it, and if the contents are the same, we'll restore the original date.
	# This way we avoid unnecessary recompilation of the kernel; even if the .config contents
	# have not changed, the date will be different, and Kbuild will at least re-link everything.
	if [[ -f "${kernel_work_dir}/.config" ]]; then
		display_alert "Preserving previous kernel configuration" "${previous_config_filename}" "debug"
		run_host_command_logged cp -pv "${kernel_work_dir}/.config" "${kernel_work_dir}/${previous_config_filename}"
	fi

	# copy kernel config from configuration, userpatches
	if [[ "${KERNEL_KEEP_CONFIG}" == yes && -f "${DEST}"/config/$LINUXCONFIG.config ]]; then
		display_alert "Using previously-exported kernel config" "${DEST}/config/$LINUXCONFIG.config" "info"
		run_host_command_logged cp -pv "${DEST}/config/${LINUXCONFIG}.config" "${kernel_work_dir}/.config"
	else
		prepare_kernel_config_core_or_userpatches
		run_host_command_logged cp -pv "${kernel_config_source_filename}" "${kernel_work_dir}/.config"
	fi

	# Ensure .config ends with a newline; ./scripts/config appends via `echo >>` and
	# silently concatenates the first added option with the last line otherwise.
	sed -i -e '$a\' "${kernel_work_dir}/.config"

	# Call the extensions. This is _also_ done during the kernel artifact's prepare_version, for consistent caching.
	cd "${kernel_work_dir}" || exit_with_error "kernel_work_dir does not exist before call_extensions_kernel_config: ${kernel_work_dir}"
	call_extensions_kernel_config

	# Run olddefconfig; this is the "safe" way to update the kernel config.
	# It "updates" the config, using defaults from Kbuild files in the source tree.
	# It is worthy noting that on the first run, it builds the tools, so the host-side compiler has to be working,
	# regardless of the cross-build toolchain.
	cd "${kernel_work_dir}" || exit_with_error "kernel_work_dir does not exist: ${kernel_work_dir}"
	# KCONFIG_WARN_CHANGED_INPUT (Linux 7.3+) lists the options that Kconfig changed, eg, due to an unmet dependency.
	declare olddefconfig_output="${kernel_work_dir}/.config.armbian.olddefconfig" line
	run_kernel_make KCONFIG_WARN_CHANGED_INPUT=1 olddefconfig "2>&1 | tee '${olddefconfig_output}'"
	while read -r line; do
		[[ "${line}" == CONFIG_*": "*" ->"* ]] || continue
		display_alert "Kconfig changed a requested option" "${line}" "wrn"
	done < "${olddefconfig_output}"
	run_host_command_logged rm -f "${olddefconfig_output}"

	display_alert "Kernel configuration" "${LINUXCONFIG}" "info"
}

# These kernel config hooks are always called twice, once without being in kernel directory and once with current directory being the kernel work directory.
# You must check with "if [[ -f .config ]]; then" in which of the two phases you are. Otherwise, functions like "kernel_config_set_y" won't work.
function call_extensions_kernel_config() {
	# Prepare arrays and dict for modifications.
	# Those will be used by the hooks called below.
	# shellcheck disable=SC2034
	declare -A opts_val=()
	# shellcheck disable=SC2034
	declare -a opts_y=() opts_n=() opts_m=()

	# kernel_config_set_* append to this array; ensure it exists globally so their
	# changes survive for artifact versioning even when no caller pre-declared it.
	if ! declare -p kernel_config_modifying_hashes > /dev/null 2>&1; then
		# shellcheck disable=SC2034
		declare -ga kernel_config_modifying_hashes=()
	fi

	# Run the core-armbian config modifications here, built-in extensions:
	call_extension_method "armbian_kernel_config" <<- 'ARMBIAN_KERNEL_CONFIG'
		*Armbian-core default hook point for pre-olddefconfig Kernel config modifications*
		NOT for user consumption. Do NOT use this hook, this is internal to Armbian.
		Instead, use `custom_kernel_config` which runs later and can undo anything done by this step.
		IMPORTANT: this hook might be run multiple times, and one of them might not have a .config in place!
		Therefore, please check with "if [[ -f .config ]]; then" if you want to modify the kernel config.
		Either way, the hook _must_ add representative changes to the `kernel_config_modifying_hashes` array, for kernel config hashing.
		Please note: Manually changing options doesn't check the validity of the .config file. Check for warnings in your build log.
	ARMBIAN_KERNEL_CONFIG

	# Custom hooks receive a clean / updated config; depending on their modifications, they may need to run olddefconfig again.
	call_extension_method "custom_kernel_config" <<- 'CUSTOM_KERNEL_CONFIG'
		*Kernel .config is in place, still clean from git version*
		Called after ${LINUXCONFIG}.config is put in place (.config).
		A good place to customize the .config directly.
		Armbian default Kconfig modifications have already been applied and can be overriden.
		IMPORTANT: this hook might be run multiple times, and one of them might not have a .config in place!
		Therefore, please check with "if [[ -f .config ]]; then" if you want to modify the kernel config.
		Either way, the hook _must_ add representative changes to the `kernel_config_modifying_hashes` array, for kernel config hashing.
		Please note: Manually changing options doesn't check the validity of the .config file. Check for warnings in your build log.
	CUSTOM_KERNEL_CONFIG

	# Apply the modifications set in the arrays/dict
	armbian_kernel_config_apply_opts_from_arrays
}

# Rewrites the array named by ${1}, spelling every announced option with the CONFIG_ prefix.
#
# Hooks name options either way and scripts/config accepts both, so the two spellings mean the
# same option and must collapse to one key before the last-assignment-wins reduction: otherwise
# a hook that overrides an earlier one under the other spelling leaves both entries in the hash.
function kernel_config_canonicalize_modifications() {
	declare -n announcements="${1}"

	declare -a canonical=()
	declare entry
	for entry in "${announcements[@]}"; do
		# Announcements without a value (free-form markers such as `mod2noconfig`) name no option.
		if [[ "${entry}" == *"="* ]] && [[ "${entry}" != CONFIG_* ]]; then
			entry="CONFIG_${entry}"
		fi
		canonical+=("${entry}")
	done

	announcements=("${canonical[@]}")
}

# Removes announced kernel config modifications that the source config already declares.
#
# Hooks announce every option they touch, and those announcements feed the kernel artifact
# version. An option set to the value the source config already carries produces the very same
# kernel, yet still moves the version, and so cuts the board off from the published kernel debs.
#
# Reads and rewrites the array named by ${1}; ${2} is the source config file to compare against.
# Announcements that are not `OPTION=value` pairs (free-form markers such as `mod2noconfig`)
# carry nothing to compare and are always kept.
function kernel_config_drop_modifications_matching_file() {
	declare -n modifications="${1}"
	declare config_file="${2}"

	[[ -f "${config_file}" ]] || return 0

	declare -A config_file_values=()
	declare line key value
	# Some tracked configs end without a newline, so take what read() leaves behind at EOF.
	while IFS="" read -r line || [[ -n "${line}" ]]; do
		case "${line}" in
			CONFIG_*=*)
				key="${line%%=*}"
				value="${line#*=}"
				;;
			"# CONFIG_"*" is not set")
				key="${line#\# }"
				key="${key%% is not set}"
				value="n"
				;;
			*)
				continue
				;;
		esac
		config_file_values["${key}"]="${value}"
	done < "${config_file}"

	declare -a kept=()
	declare -i dropped=0
	declare entry
	for entry in "${modifications[@]}"; do
		if [[ "${entry}" != *"="* ]]; then
			kept+=("${entry}")
			continue
		fi
		key="${entry%%=*}"
		value="${entry#*=}"
		# Hooks name options with or without the CONFIG_ prefix; scripts/config accepts both.
		[[ "${key}" != CONFIG_* ]] && key="CONFIG_${key}"
		if [[ -v "config_file_values[${key}]" ]] && [[ "${config_file_values[${key}]}" == "${value}" ]]; then
			display_alert "Kernel config modification already in the source config" "${entry}" "debug"
			dropped+=1
			continue
		fi
		kept+=("${entry}")
	done

	if [[ ${dropped} -gt 0 ]]; then
		display_alert "Kernel config modifications that change nothing" "${dropped} of ${#modifications[@]} ignored for versioning" "debug"
	fi

	modifications=("${kept[@]}")
}

function kernel_config_finalize() {
	# Now, compare the .config with the previous one, and if they are the same, restore the original date.
	# This way we avoid unnecessary recompilation of the kernel; even if the .config contents
	# have not changed, the date will be different, and Kbuild will at least re-link everything.
	if [[ -f "${kernel_work_dir}/${previous_config_filename}" ]]; then
		# from "man cmp": Exit status is 0 if inputs are the same, 1 if different, 2 if trouble.
		if cmp "${kernel_work_dir}/.config" "${kernel_work_dir}/${previous_config_filename}"; then
			display_alert "Kernel configuration unchanged from previous run" "optimizing for fast rebuilds" "cachehit"
			run_host_command_logged cp -pv "${kernel_work_dir}/${previous_config_filename}" "${kernel_work_dir}/.config"
		else
			display_alert "Kernel configuration changed from previous build" "optimizing for correctness" "info"
			# ad: added lines; de: deleted lines; hd: header lines; ln: line numbers
			# run_host_command_logged diff -u --color=always "--palette='rs=0:hd=1:ad=33:de=37:ln=36'" "${kernel_work_dir}/${previous_config_filename}" "${kernel_work_dir}/.config" "|| true" # no errors please
		fi
		# either way, remove the previous file
		run_host_command_logged rm -f "${kernel_work_dir}/${previous_config_filename}"
	fi
}

function kernel_config_export() {
	# export defconfig
	run_kernel_make savedefconfig

	# store kernel defconfig in easily reachable place (output dir)
	mkdir -p "${DEST}"/config
	display_alert "Exporting new kernel defconfig" "$DEST/config/$LINUXCONFIG.config" "info"
	echo "# Armbian defconfig generated with ${KERNEL_MAJOR_MINOR}" > "${DEST}/config/${LINUXCONFIG}.config"
	run_host_command_logged cat defconfig >> "${DEST}/config/${LINUXCONFIG}.config"

	# store back into original LINUXCONFIG too, if it came from there, so it's pending commits when done.
	if [[ "${kernel_config_source_filename}" != "" ]]; then
		display_alert "Exporting new kernel config - git commit pending" "${kernel_config_source_filename}" "info"
		run_host_command_logged cp -pv "${DEST}/config/${LINUXCONFIG}.config" "${kernel_config_source_filename}"
	fi
}
