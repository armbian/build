#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

# All those runner helper functions have a particular non-quoting style.
# callers might need to force quote with bash's @Q modifier.

# Define a wrapper function for pv to prevent terminal hangs on PTY size queries in non-interactive/background environments
function pv() {
	if [[ -t 2 && -z "${ARMBIAN_RELAUNCHED}" && "${TERM}" != "dumb" ]]; then
		command pv "$@"
	else
		local files=()
		while [[ $# -gt 0 ]]; do
			case "$1" in
				--)
					shift
					files+=("$@")
					break
					;;
				-s|-N|-L|-B|-R|-P|-w|-H|--size|--name|--rate-limit|--buffer-size|--remote|--pidfile|--width|--height)
					shift
					[[ $# -gt 0 ]] && shift
					;;
				-*)
					shift 1
					;;
				*)
					files+=("$1")
					shift
					;;
			esac
		done
		if [[ ${#files[@]} -gt 0 ]]; then
			cat "${files[@]}"
		else
			cat
		fi
	fi
}
export -f pv




# shortcut
function chroot_sdcard_apt_get_install() {
	chroot_sdcard_apt_get --no-install-recommends install "$@"
}

function chroot_sdcard_apt_get_install_download_only() {
	chroot_sdcard_apt_get --no-install-recommends --download-only install "$@"
}

function chroot_sdcard_apt_get_install_dry_run() {
	local logging_filter=""
	if [[ "${SHOW_DEBUG}" != "yes" ]]; then
		logging_filter="2>&1 | { grep --line-buffered -v -e '^Conf ' -e '^Inst ' || true; }"
	fi
	# do it twice if it fails once; second time with more logging (default is "-qq")
	chroot_sdcard_apt_get --no-install-recommends --dry-run install "$@" "${logging_filter}" ||
		apt_logging="-q" chroot_sdcard_apt_get --no-install-recommends --dry-run install "$@" "${logging_filter}"
}

function chroot_sdcard_apt_get_update() {
	apt_logging="-q" chroot_sdcard_apt_get update
}

function chroot_sdcard_apt_get_remove() {
	DONT_MAINTAIN_APT_CACHE="yes" chroot_sdcard_apt_get remove "$@"
}

function chroot_sdcard_custom_with_apt_logic() {
	declare command="${1}"
	shift
	chroot_command="${command}" chroot_sdcard_apt_get "$@"
}

function chroot_sdcard_apt_get() {
	acng_check_status_or_restart # make sure apt-cacher-ng is running OK.
	declare apt_get_command="${chroot_command:-"apt-get"}"
	declare default_apt_logging="-qq"
	if [[ "${SHOW_DEBUG}" == "yes" ]]; then
		default_apt_logging=""
	fi

	local -a apt_params=("-y" "${apt_logging:-"$default_apt_logging"}") # super quiet by default, but can be tweaked up, for update for example
	if [[ "${MANAGE_ACNG}" == "yes" ]]; then
		display_alert "Using managed apt-cacher-ng" "http://localhost:3142" "debug"
		apt_params+=(
			-o "Acquire::http::Proxy=\"http://${APT_PROXY_ADDR:-"localhost:3142"}\""
			-o "Acquire::http::Proxy::localhost=\"DIRECT\""
		)
	elif [[ -n "${APT_PROXY_ADDR}" ]]; then
		display_alert "Using unmanaged apt mirror" "http://${APT_PROXY_ADDR}" "debug"
		apt_params+=(
			-o "Acquire::http::Proxy=\"http://${APT_PROXY_ADDR}\""
			-o "Acquire::http::Proxy::localhost=\"DIRECT\""
		)
	else
		display_alert "Not using apt-cacher-ng, nor proxy" "no proxy/acng" "debug"
	fi

	apt_params+=(-o "Dpkg::Use-Pty=0") # Please be quiet

	# Prevent dpkg from prompting about modified conffiles in non-interactive chroot builds.
	# Without this, packages like ubuntu-pro-client that ship modified conffiles (e.g.
	# /etc/apt/apt.conf.d/20apt-esm-hook.conf) will prompt on stdin, get EOF, and fail.
	# --force-confdef: use dpkg's default action (no prompt)
	# --force-confold: if the default is ambiguous, keep the existing conffile
	apt_params+=(-o "Dpkg::Options::=--force-confdef")
	apt_params+=(-o "Dpkg::Options::=--force-confold")

	# --list-cleanup
	#     This option is on by default; use --no-list-cleanup to turn it off. When it is on, apt-get will
	#     automatically manage the contents of /var/lib/apt/lists to ensure that obsolete files are erased. The only
	#     reason to turn it off is if you frequently change your sources list. Configuration Item:
	#     APT::Get::List-Cleanup.
	apt_params+=(-o "APT::Get::List-Cleanup=0") # Armbian frequently changes ours sources list; it's dynamic via aggregation

	# Harden apt against transient mirror / proxy / DNS failures:
	#   Acquire::Retries=3          - retry a failed download a few times instead of
	#                                 dying on the first blip (apt does not retry at all
	#                                 otherwise; a flaky mirror/acng/DNS then fails hard).
	#   APT::Update::Error-Mode=any - make `apt-get update` a HARD failure when ANY index
	#                                 fails, so the build aborts *at update* with the real
	#                                 cause (e.g. "Temporary failure resolving ...") rather
	#                                 than continuing with empty package lists and dying
	#                                 later at install with a misleading
	#                                 "E: Unable to locate package ...". Ignored by the
	#                                 non-update apt-get subcommands.
	apt_params+=(-o "Acquire::Retries=3")
	apt_params+=(-o "APT::Update::Error-Mode=any")

	# DPkg::Lock::Timeout: wait for the apt-archives lock instead of failing
	# instantly. The apt cache dir (cache/aptcache/<release>-<arch>) is shared by
	# concurrent builds of the same release+arch; when another build (in a
	# different runner/PID namespace) holds the lock, apt otherwise dies at once
	# with
	#   E: Could not get lock /var/cache/apt/archives/lock. It is held by process 0
	#   E: Unable to lock directory /var/cache/apt/archives/
	# ("process 0" = the real holder is in another namespace). Waiting lets apt
	# acquire the lock once that build finishes, instead of aborting this one.
	apt_params+=(-o "DPkg::Lock::Timeout=300")

	if [[ "${DONT_MAINTAIN_APT_CACHE:-no}" == "yes" ]]; then
		# Configure Clean-Installed to off
		display_alert "Configuring APT to not clean up the cache" "APT will not clean up the cache" "debug"
		apt_params+=(-o "APT::Clean-Installed=0")
	fi

	# Allow for clean-environment apt-get
	local -a prelude_clean_env=()
	if [[ "${use_clean_environment:-no}" == "yes" ]]; then
		display_alert "Running with clean environment" "$*" "debug"
		prelude_clean_env=("env" "-i")
	fi

	declare apt_cache_mounted
	apt_cache_mount apt_cache_mounted "before '${apt_get_command} $*'"

	declare -a extra_envs=("DEBIAN_FRONTEND=noninteractive")
	# shellcheck disable=SC2154 # extra_apt_envs is defined in the caller
	if [[ "${#extra_apt_envs[@]}" -gt 0 ]]; then
		extra_envs+=("${extra_apt_envs[@]}")
	else
		display_alert "No extra envs for apt" "none" "debug"
	fi

	display_alert "Extra envs for apt:" "${extra_envs[*]@Q}" "debug"

	local chroot_apt_result=1
	if [[ "${apt_get_command}" == "apt-get" ]]; then
		chroot_sdcard "${prelude_clean_env[@]}" "${extra_envs[@]}" apt-get "${apt_params[@]}" "$@" && chroot_apt_result=0
	else
		# custom case: does not pass the apt parameters; but envs are passed normally.
		chroot_sdcard "${prelude_clean_env[@]}" "${extra_envs[@]}" "${apt_get_command}" "$@" && chroot_apt_result=0
	fi

	apt_cache_umount "${apt_cache_mounted}" "after '${apt_get_command} $*'"

	return $chroot_apt_result
}

# Mount the host apt caches (debs and package lists) into the SDCARD.
# Does nothing when they are already mounted, for example around extension hooks.
# Call: apt_cache_mount <var> <description>. Sets <var> to "yes" only when this call mounted them.
function apt_cache_mount() {
	declare -n __apt_cache_mounted_ref="${1}"
	__apt_cache_mounted_ref="no"
	local_apt_deb_cache_prepare "${2}" # sets LOCAL_APT_CACHE_INFO
	[[ "${LOCAL_APT_CACHE_INFO[USE]}" == "yes" ]] || return 0
	skip_error_info="yes" run_host_command_logged mkdir -pv "${LOCAL_APT_CACHE_INFO[SDCARD_DEBS_DIR]}" "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}"
	if mountpoint -q "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}"; then
		display_alert "Local apt cache already mounted" "${2}" "debug"
		return 0
	fi
	display_alert "Mounting local apt deb cache dir" "${LOCAL_APT_CACHE_INFO[SDCARD_DEBS_DIR]}" "debug"
	skip_error_info="yes" run_host_command_logged mount --bind "${LOCAL_APT_CACHE_INFO[HOST_DEBS_DIR]}" "${LOCAL_APT_CACHE_INFO[SDCARD_DEBS_DIR]}"
	display_alert "Mounting local apt list cache dir" "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}" "debug"
	skip_error_info="yes" run_host_command_logged mount --bind "${LOCAL_APT_CACHE_INFO[HOST_LISTS_DIR]}" "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}"
	__apt_cache_mounted_ref="yes"
}

# Call: apt_cache_umount <value set by apt_cache_mount> <description>. Unmounts only what that call mounted.
function apt_cache_umount() {
	[[ "${1}" == "yes" ]] || return 0
	local_apt_deb_cache_prepare "${2}" # sets LOCAL_APT_CACHE_INFO
	display_alert "Unmounting apt deb cache dir" "${LOCAL_APT_CACHE_INFO[SDCARD_DEBS_DIR]}" "debug"
	run_host_command_logged umount "${LOCAL_APT_CACHE_INFO[SDCARD_DEBS_DIR]}"
	display_alert "Unmounting apt list cache dir" "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}" "debug"
	run_host_command_logged umount "${LOCAL_APT_CACHE_INFO[SDCARD_LISTS_DIR]}"
}

# please, please, unify around this function.
function chroot_sdcard() {
	# LC_ALL/LANG/LANGUAGE: clear the host's locale before entering the
	# chroot — the target rootfs usually hasn't generated the host's locale
	# yet, producing noisy "bash: warning: setlocale: LC_ALL: cannot change
	# locale" on every chroot_sdcard call. Individual commands that need a
	# specific locale (dpkg-divert, locale-gen) set LC_ALL=C explicitly.
	# SUDO_USER: clear so chroot commands don't try to look up the host
	# builder's username (which doesn't exist inside the rootfs).
	raw_command="$*" raw_extra="chroot_sdcard" TMPDIR="" LC_ALL="C" LANG="C" LANGUAGE="" SUDO_USER="" \
		run_host_command_logged_raw chroot "${SDCARD}" /usr/bin/env bash -e -o pipefail -c "$*"
}

# please, please, unify around this function.
function chroot_mount() {
	raw_command="$*" raw_extra="chroot_mount" TMPDIR="" LC_ALL="C" LANG="C" LANGUAGE="" SUDO_USER="" \
		run_host_command_logged_raw chroot "${MOUNT}" /usr/bin/env bash -e -o pipefail -c "$*"
}

# This should be used if you need to capture the stdout produced by the command. It is NOT logged, and NOT run thru bash, and NOT quoted.
function chroot_sdcard_with_stdout() {
	TMPDIR="" chroot "${SDCARD}" "$@"
}

function chroot_custom_long_running() { # any pipe causes the left-hand side to subshell and caos ensues. it's just like chroot_custom()
	local target=$1
	shift
	raw_command="$*" raw_extra="chroot_custom_long_running" TMPDIR="" LC_ALL="C" LANG="C" LANGUAGE="" SUDO_USER="" run_host_command_logged_raw chroot "${target}" /usr/bin/env bash -e -o pipefail -c "$*"
}

function chroot_custom() {
	local target=$1
	shift
	raw_command="$*" raw_extra="chroot_custom" TMPDIR="" LC_ALL="C" LANG="C" LANGUAGE="" SUDO_USER="" run_host_command_logged_raw chroot "${target}" /usr/bin/env bash -e -o pipefail -c "$*"
}

# For installing packages host-side. Not chroot!
function host_apt_get_install() {
	host_apt_get --no-install-recommends install "$@"
}

# For running apt-get stuff host-side. Not chroot!
function host_apt_get() {
	local -a apt_params=("-y" "-qq")
	apt_params+=(-o "Dpkg::Use-Pty=0") # Please be quiet
	run_host_command_logged DEBIAN_FRONTEND=noninteractive apt-get "${apt_params[@]}" "$@"
}

# For host-side invocations of binaries we _know_ are x86-only.
# Determine if we're building on non-amd64, and if so, which qemu binary to use.
function run_host_x86_binary_logged() {
	local -a qemu_invocation
	local target_bin_arch target_bin_desc qemu_arch qemu_bin qemu_ld_prefix invoked_bin
	target_bin_arch="unknown - file util missing"
	invoked_bin="$1"
	if [[ -f /usr/bin/file ]]; then
		target_bin_desc="$(file -b "${invoked_bin}")"
		target_bin_arch="$(echo $target_bin_desc | cut -d ',' -f 1,2 | tr -d '\n')" # obtain the ELF name from the binary using 'file'
	else
		exit_with_error "file util missing"
	fi
	qemu_invocation=("$@")                   # Default to calling directly, without qemu.
	if [[ "$(uname -m)" != "x86_64" ]]; then # If we're NOT on x86...
		case "${target_bin_arch}" in
			*"x86-64"*) qemu_arch='x86_64' ;;
			*"80386"*) qemu_arch='i386' ;;
			*"i386"*) qemu_arch='i386' ;;
			*)
				exit_with_error "Unexpected binary architecture (${target_bin_arch}) for '${invoked_bin}'"
				;;
		esac
		#FIXME: check if qemu_ld_prefix exists? Note that some vendor binaries may be statically linked
		qemu_ld_prefix="/usr/${qemu_arch}-linux-gnu"

		if [[ -f /usr/bin/qemu-${qemu_arch}-static ]]; then
			qemu_bin="/usr/bin/qemu-${qemu_arch}-static"
		elif [[ -f /usr/bin/qemu-${qemu_arch} ]]; then
			qemu_bin="/usr/bin/qemu-${qemu_arch}"
		else
			exit_with_error "Can't find appropriate qemu binary for running '$1' on $(uname -m), missing packages?"
		fi
		display_alert "Using $qemu_bin for running on $(uname -m)" "$1 (${target_bin_arch})" "debug"
		if [[ "${target_bin_desc}" == *"statically linked"* ]]; then
			qemu_invocation=("$qemu_bin" "$@")
		elif [[ -d "${qemu_ld_prefix}" ]]; then
			qemu_invocation=("$qemu_bin" "-L" "${qemu_ld_prefix}" "$@")
		else
			exit_with_error "Missing cross-libs at ${qemu_ld_prefix}"
		fi
	else
		display_alert "Not using qemu for running x86 binary on $(uname -m)" "$1 (${target_bin_arch})" "debug"
	fi
	local -a actual_invocation=('env' '-u' 'QEMU_CPU' "${qemu_invocation[@]}")
	# `env -u QEMU_CPU` will unset any possible specified CPUs to emulate, as in config/sources/arm64.conf
	run_host_command_logged "${actual_invocation[*]@Q}" # Exit with this result code
}

# Run simple and exit with it's code. Exactly the same as run_host_command_logged(). Used to have pv pipe, but that causes chaos.
function run_host_command_logged_long_running() {
	raw_command="${raw_command:-"$*"}" run_host_command_logged_raw /usr/bin/env bash -e -o pipefail -c "$*"
}

# run_host_command_logged is the very basic, should be used for everything, but, please use helpers above, this is very low-level.
function run_host_command_logged() {
	raw_command="${raw_command:-"$*"}" run_host_command_logged_raw /usr/bin/env bash -e -o pipefail -c "$*"
}

# for interactive, dialog-like host-side invocations. no redirections performed, but same bash usage and expansion, for consistency.
function run_host_command_dialog() {
	/usr/bin/env bash -e -o pipefail -c "$*"
}

# do NOT use directly, it does NOT expand the way it should (through bash)
function run_host_command_logged_raw() {
	# Log the command to the current logfile, so it has context of what was run.
	# The real command might be very long, so, if raw_command is defined, log that instead.
	display_alert "${raw_command:-"$*"}" "" "command" # A special 'command' level.

	# In this case I wanna KNOW exactly what failed, thus disable errexit, then re-enable immediately after running.
	set +e
	local exit_code=666
	local seconds_start=${SECONDS} # Bash has a builtin SECONDS that is seconds since start of script
	"$@" 2>&1                      # redirect stderr to stdout. $* is NOT $@!
	exit_code=$?
	set -e

	if [[ ${exit_code} != 0 ]]; then
		if [[ -f "${CURRENT_LOGFILE}" ]]; then # echo -e "\033[91mBright Red\033[0m"
			echo -e "${bright_red_color:-}-->--> command failed with error code ${exit_code} after $((SECONDS - seconds_start)) seconds${normal_color:-}" >> "${CURRENT_LOGFILE}"
		fi

		# send these _ONLY_ to logfile. there's enough on screen already...
		display_alert_skip_screen=1 display_alert "stacktrace for failed command" "exit code ${exit_code}:$*\n$(stack_color="${magenta_color:-}" show_caller_full)" "wrn"

		# Obtain extra info about error, eg, log files produced, extra messages set by caller, etc.
		if [[ "${skip_error_info:-"no"}" != "yes" ]]; then
			logging_enrich_run_command_error_info
		fi
	fi

	if [[ "${skip_error_info:-"no"}" != "yes" ]]; then
		logging_clear_run_command_error_info # clear the error info vars, always, otherwise they'll leak into the next invocation.
	fi

	return ${exit_code} #  exiting with the same error code as the original error
}

function logging_clear_run_command_error_info() {
	# Unset those globals; they're only valid for the first invocation of a runner helper function after they're set.
	unset if_error_detail_message
	declare -ag if_error_find_files_sdcard=() # declare as global, empty array
}

function logging_enrich_run_command_error_info() {
	declare -a found_files=()

	for path in "${if_error_find_files_sdcard[@]}"; do
		display_alert "Searching for if_error_find_files_sdcard files" "${SDCARD}/${path}" "debug"
		declare -a sdcard_files
		if [[ "${path}" == /* ]]; then # if path begins with a slash, we need to use path-matching and prepend an "*" asterisk.
			mapfile -t sdcard_files < <(find "${SDCARD}" -type f -path "*${path}")
		else # if path does not begin with a slash, we need to use name-matching.
			mapfile -t sdcard_files < <(find "${SDCARD}" -type f -name "${path}")
		fi
		declare -i num_files_found=0
		num_files_found="${#sdcard_files[@]}"
		display_alert "Found if_error_find_files_sdcard files" "${num_files_found} files: ${sdcard_files[*]}" "err"
		found_files+=("${sdcard_files[@]}") # add to result
	done

	for found_file in "${found_files[@]}"; do
		# Log to asset, so it's available in the HTML log
		LOG_ASSET="chroot_error_context__$(basename "${found_file}")" do_with_log_asset cat "${found_file}"

		display_alert "File contents for error context" "${found_file}" "err"
		cat "${found_file}" 1>&2 # to stderr
	done

	### if_error_detail_message, array: messages to display if the command failed.
	if [[ -n ${if_error_detail_message} ]]; then
		display_alert "Error context msg" "${if_error_detail_message}" "err"
	fi
}
