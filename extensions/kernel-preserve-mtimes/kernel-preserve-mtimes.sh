#!/usr/bin/env bash
# @description Keeps kernel rebuilds incremental: puts back the mtime of every kernel source file whose content the checkout, clean and re-patching left unchanged, so make only rebuilds what really changed. Enabled by default, except with `PATCHES_TO_GIT=yes`; opt out with `KERNEL_PRESERVE_MTIMES=no`.

#
# SPDX-License-Identifier: GPL-2.0
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/
#
# Every kernel build rewrites each patched file, even when nothing changed:
# fetch_from_repo's 'git checkout -f' + 'git clean', the patcher's 'git reset --hard' and untracked-file
# removal, then the patches themselves. The patcher only ever raises mtimes (#9028), so every patched file
# ends up dated "now". Patched headers (include/linux/*.h, dt-bindings, ...) then make Kbuild recompile
# thousands of objects, all DTBs, relink vmlinux and redo BTF for every module, on every build.
#
# Snapshot (size, mtime, sha256) of the modified and untracked files before the worktree is touched;
# once patched, files with identical bytes get their old mtime back. Changed files keep "now".
# The snapshot lives in this build's WORKDIR, never in the worktree: worktrees are shared per
# <major.minor>__<family>__<arch> by several branches and boards, and a snapshot is only valid for
# the run that took it.

function kernel_pre_prepare_git__kernel_preserve_mtimes_snapshot() {
	[[ -d "${kernel_work_dir}/.git" || -f "${kernel_work_dir}/.git" ]] || return 0 # first build: nothing to preserve
	if [[ ! -d "${WORKDIR}" ]]; then # the snapshot lives in WORKDIR; a command that doesn't create it must not fail here
		display_alert "Kernel source mtimes" "no WORKDIR (${WORKDIR}); not preserving mtimes" "warn"
		return 0
	fi
	LOG_SECTION="kernel_preserve_mtimes_snapshot" do_with_logging kernel_preserve_mtimes_run snapshot
}

function kernel_post_patching__kernel_preserve_mtimes_restore() {
	[[ -f "$(kernel_preserve_mtimes_snapshot_file)" ]] || return 0 # no snapshot was taken
	LOG_SECTION="kernel_preserve_mtimes_restore" do_with_logging kernel_preserve_mtimes_run restore
}

function kernel_preserve_mtimes_snapshot_file() {
	echo "${WORKDIR:?}/kernel-preserve-mtimes-$(basename "${kernel_work_dir:?}").json"
}

# <snapshot|restore>
function kernel_preserve_mtimes_run() {
	declare action="${1}"
	declare snapshot_file output_file
	snapshot_file="$(kernel_preserve_mtimes_snapshot_file)"
	output_file="${WORKDIR}/kernel-preserve-mtimes-${action}.txt"

	git_ensure_safe_directory "${kernel_work_dir}" # this runs before fetch_from_repo would mark it

	# Host python, stdlib only: the patching venv isn't prepared yet before kernel_prepare_git.
	# run_host_command_logged runs its arguments through 'bash -c', hence the @Q quoting.
	declare script="${EXTENSION_DIR}/worktree_mtimes.py"
	run_host_command_logged python3 -I "${script@Q}" "${action}" "${kernel_work_dir@Q}" "${snapshot_file@Q}" ">" "${output_file@Q}"

	declare summary
	summary="$(head -n 1 "${output_file}")"
	display_alert "Kernel source mtimes ${action}" "${summary}" "info"

	if [[ "${action}" == "restore" ]]; then
		# What make will rebuild because of patching ("changed": other content; "new": not patched/present last build): show some, log all.
		declare -i shown=0 max_shown=20
		declare line
		while IFS= read -r line; do
			if [[ ${shown} -lt ${max_shown} ]]; then
				display_alert "Kernel source file changed since last build" "${line}" "info"
			fi
			shown+=1
		done < <(grep -E '^(changed|new): ' "${output_file}" || true)
		[[ ${shown} -gt ${max_shown} ]] && display_alert "Kernel source files changed since last build" "${shown} in total; see the log" "info"
		run_host_command_logged cat "${output_file}"
		run_host_command_logged rm -f "${snapshot_file}"
	fi
	run_host_command_logged rm -f "${output_file}"
}
