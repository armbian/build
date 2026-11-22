#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

function run_tool_oras() {
	# Default version
	ORAS_VERSION=${ORAS_VERSION:-1.4.0} # https://github.com/oras-project/oras/releases
	#ORAS_VERSION=${ORAS_VERSION:-"1.0.0-rc.1"} # https://github.com/oras-project/oras/releases

	declare non_cache_dir="/armbian-tools/oras" # To deploy/reuse cached ORAS in a Docker image.

	if [[ -z "${DIR_ORAS}" ]]; then
		display_alert "DIR_ORAS is not set, using default" "ORAS" "debug"

		if [[ "${deploy_to_non_cache_dir:-"no"}" == "yes" ]]; then
			DIR_ORAS="${non_cache_dir}" # root directory.
			display_alert "Deploying ORAS to non-cache dir" "DIR_ORAS: ${DIR_ORAS}" "debug"
		else
			if [[ -n "${SRC}" ]]; then
				DIR_ORAS="${SRC}/cache/tools/oras"
			else
				display_alert "Missing DIR_ORAS, or SRC fallback" "DIR_ORAS: ${DIR_ORAS}; SRC: ${SRC}" "ORAS" "err"
				return 1
			fi
		fi
	else
		display_alert "DIR_ORAS is set to ${DIR_ORAS}" "ORAS" "debug"
	fi

	mkdir -p "${DIR_ORAS}"

	declare MACHINE="${BASH_VERSINFO[5]}" ORAS_OS ORAS_ARCH
	display_alert "Running ORAS" "ORAS version ${ORAS_VERSION}" "debug"
	MACHINE="${BASH_VERSINFO[5]}"
	case "$MACHINE" in
		*darwin*) ORAS_OS="darwin" ;;
		*linux*) ORAS_OS="linux" ;;
		*)
			exit_with_error "unknown os: $MACHINE"
			;;
	esac

	case "$MACHINE" in
		*aarch64*) ORAS_ARCH="arm64" ;;
		*x86_64*) ORAS_ARCH="amd64" ;;
		*riscv64*)
			ORAS_ARCH="riscv64"
			ORAS_VERSION="1.2.0-beta.1" # Only v1.2.0-beta.1+ has risv64 support
			;;
		*loongarch64*)
			ORAS_ARCH="loong64"
			ORAS_VERSION="1.3.0-beta.3-loong64" # Only v1.3.0-beta.3-loong64+ has loong64 support
			ORAS_REPO="amazingfate"             # This is my fork repo, we can delete it if oras releases official loong64 binary in the future
			;;
		*)
			exit_with_error "unknown arch: $MACHINE"
			;;
	esac

	declare ORAS_FN="oras_${ORAS_VERSION}_${ORAS_OS}_${ORAS_ARCH}"
	declare ORAS_FN_TARXZ="${ORAS_FN}.tar.gz"
	declare DOWN_URL="${GITHUB_SOURCE:-"https://github.com"}/${ORAS_REPO:-"oras-project"}/oras/releases/download/v${ORAS_VERSION}/${ORAS_FN_TARXZ}"
	declare ORAS_BIN="${DIR_ORAS}/${ORAS_FN}"
	declare ACTUAL_VERSION

	# Check if we have a cached version in a Docker image, and copy it over before possibly updating it.
	if [[ "${deploy_to_non_cache_dir:-"no"}" != "yes" && -d "${non_cache_dir}" && ! -f "${ORAS_BIN}" ]]; then
		display_alert "Using cached ORAS from Docker image" "ORAS" "debug"
		run_host_command_logged cp -r "${non_cache_dir}/"* "${DIR_ORAS}/"
	fi

	if [[ ! -f "${ORAS_BIN}" ]]; then
		do_with_retries 5 try_download_oras_tooling
	fi
	ACTUAL_VERSION="$("${ORAS_BIN}" version | grep "^Version" | xargs echo -n)"
	display_alert "Running ORAS ${ACTUAL_VERSION}" "ORAS" "debug"

	if [[ "${deploy_to_non_cache_dir:-"no"}" == "yes" ]]; then
		display_alert "Deployed ORAS to non-cache dir" "DIR_ORAS: ${DIR_ORAS}" "debug"
		return 0 # don't actually execute.
	fi

	# Run oras, possibly with retries...
	declare ORAS_HOME="${HOME:-"${TMPDIR}"}" # oras _requires_ a HOME to work atleast in 1.2+
	declare -a oras_proxy_env=(
		"http_proxy=${http_proxy:-${HTTP_PROXY:-}}"
		"https_proxy=${https_proxy:-${HTTPS_PROXY:-}}"
		"HTTP_PROXY=${HTTP_PROXY:-${http_proxy:-}}"
		"HTTPS_PROXY=${HTTPS_PROXY:-${https_proxy:-}}"
		"ftp_proxy=${ftp_proxy:-${FTP_PROXY:-}}"
		"FTP_PROXY=${FTP_PROXY:-${ftp_proxy:-}}"
		"no_proxy=${no_proxy:-${NO_PROXY:-}}"
		"NO_PROXY=${NO_PROXY:-${no_proxy:-}}"
		"APT_PROXY_ADDR=${APT_PROXY_ADDR:-}"
	)
	display_alert "Running ORAS ${ACTUAL_VERSION}" "HOME='${ORAS_HOME}'; retries='${retries:-1}'; cmdline: $*" "debug"
	if [[ "${retries:-1}" -gt 1 ]]; then
		display_alert "Calling ORAS with retries ${retries}" "$*" "debug"
		sleep_seconds="30" do_with_retries "${retries}" env -i "HOME=${ORAS_HOME}" "${oras_proxy_env[@]}" "${ORAS_BIN}" "$@"
	else
		# If any parameters passed, call ORAS, otherwise exit. We call it this way (sans-parameters) early to prepare ORAS tooling.
		if [[ $# -eq 0 ]]; then
			display_alert "No parameters passed to ORAS" "ORAS" "debug"
			return 0
		fi

		display_alert "Calling ORAS" "$*" "debug"
		env -i "HOME=${ORAS_HOME}" "${oras_proxy_env[@]}" "${ORAS_BIN}" "$@"
	fi
}

function try_download_oras_tooling() {
	display_alert "MACHINE: ${MACHINE}" "ORAS" "debug"
	display_alert "Down URL: ${DOWN_URL}" "ORAS" "debug"
	display_alert "ORAS_BIN: ${ORAS_BIN}" "ORAS" "debug"

	display_alert "Downloading required" "ORAS tooling${RETRY_FMT_MORE_THAN_ONCE}" "info"
	run_host_command_logged curl -fL#o "${ORAS_BIN}.tar.gz.tmp" "${DOWN_URL}" || {
		return 1
	}
	run_host_command_logged mv "${ORAS_BIN}.tar.gz.tmp" "${ORAS_BIN}.tar.gz"
	run_host_command_logged tar -xf "${ORAS_BIN}.tar.gz" -C "${DIR_ORAS}" "oras"
	run_host_command_logged rm -rf "${ORAS_BIN}.tar.gz"
	run_host_command_logged mv "${DIR_ORAS}/oras" "${ORAS_BIN}"
	run_host_command_logged chmod +x "${ORAS_BIN}"
}

# Derive "https://github.com/<owner>/<repo>" from OCI coordinates shaped like
# "ghcr.io/<owner>/<repo>/<package>[:<tag>]". Echoes nothing for anything else.
#
# Only ghcr.io: the org.opencontainers.image.source link is a GitHub Container
# Registry feature, and other registries ignore it.
#
# At least three path segments are required. A flat "ghcr.io/<owner>/<package>"
# would otherwise resolve to a repository that does not exist, so it is skipped
# rather than pointed somewhere wrong.
function oci_derive_source_url() {
	declare coords="${1}"
	[[ "${coords}" != "ghcr.io/"* ]] && return 0
	coords="${coords%:*}" # drop the :tag, if any
	declare -a seg
	IFS='/' read -r -a seg <<< "${coords#ghcr.io/}"
	[[ ${#seg[@]} -lt 3 ]] && return 0
	echo "https://github.com/${seg[0]}/${seg[1]}"
}

function oras_push_artifact_file() {
	declare image_full_oci="${1}" # Something like "ghcr.io/rpardini/armbian-git-shallow/kernel-git:latest"
	declare upload_file="${2}"    # Absolute path to the file to upload including the path and name
	declare description="${3:-"missing description"}"
	declare upload_file_base_path upload_file_name
	display_alert "Pushing ${upload_file}" "ORAS to ${image_full_oci}" "info"

	declare extra_params=()
	oras_add_param_plain_http
	oras_add_param_insecure
	extra_params+=("--annotation" "org.opencontainers.image.description=${description}")

	# Connect the package to its GitHub repository. GHCR links a package to a repo
	# automatically ONLY when it is pushed with GITHUB_TOKEN; Armbian's CI pushes
	# with a PAT (the builtin token cannot write org packages), so nothing links
	# these and each package inherits no repository access permissions at all.
	# This annotation does the linking explicitly.
	#
	# It does NOT make packages public: GitHub publishes every new package as
	# private and offers no API to change that -- visibility is a web-UI action.
	# This only fixes the permissions half.
	#
	# OCI_SOURCE_URL overrides the derived value; set it to the empty string to
	# skip the annotation entirely.
	declare oci_source_url="${OCI_SOURCE_URL-$(oci_derive_source_url "${image_full_oci}")}"
	if [[ -n "${oci_source_url}" ]]; then
		extra_params+=("--annotation" "org.opencontainers.image.source=${oci_source_url}")
	fi

	# make sure file exists
	if [[ ! -f "${upload_file}" ]]; then
		display_alert "File not found: ${upload_file}" "ORAS upload" "err"
		return 1
	fi

	# split the path and the filename
	upload_file_base_path="$(dirname "${upload_file}")"
	upload_file_name="$(basename "${upload_file}")"
	display_alert "upload_file_base_path: ${upload_file_base_path}" "ORAS upload" "debug"
	display_alert "upload_file_name: ${upload_file_name}" "ORAS upload" "debug"

	pushd "${upload_file_base_path}" &> /dev/null || exit_with_error "Failed to pushd to ${upload_file_base_path} - ORAS upload"
	retries=10 run_tool_oras push "${extra_params[@]}" "${image_full_oci}" "${upload_file_name}:application/vnd.unknown.layer.v1+tar"
	popd &> /dev/null || exit_with_error "Failed to popd" "ORAS upload"
	return 0
}

# oci_read_ref_for <storage_ref>: set oci_read_ref to OCI_PROXY if it has the manifest, else to the storage.
function oci_read_ref_for() {
	declare storage_ref="${1}"
	oci_read_ref="${storage_ref}"
	if [[ -n "${OCI_PROXY}" && "${storage_ref%%/*}" == "${OCI_SERVER}" ]]; then
		oci_read_ref="${OCI_PROXY}/${storage_ref#*/}"
	fi
	oras_get_artifact_manifest "${oci_read_ref}"
	if [[ "${oras_has_manifest}" != "yes" && "${oci_read_ref}" != "${storage_ref}" ]]; then
		declare proxy_result="${oras_manifest_error}"
		oci_read_ref="${storage_ref}"
		oras_get_artifact_manifest "${oci_read_ref}"
		if [[ "${proxy_result}" == "error" ]]; then
			display_alert "OCI proxy failed, reading from storage" "${OCI_PROXY} -> ${storage_ref}" "warn"
		elif [[ "${oras_has_manifest}" == "yes" ]]; then
			display_alert "OCI proxy does not have it, reading from storage" "${OCI_PROXY} -> ${storage_ref}" "warn"
		fi
	fi
	return 0
}

# oci_pull_file <storage_ref> <read_ref> <target_dir> <target_fn>: download from read_ref, else from the storage.
function oci_pull_file() {
	declare storage_ref="${1}" read_ref="${2}" target_dir="${3}" target_fn="${4}"
	if [[ "${read_ref}" != "${storage_ref}" ]]; then
		if oras_pull_may_fail="yes" oras_pull_retries="2" oras_pull_artifact_file "${read_ref}" "${target_dir}" "${target_fn}"; then
			return 0
		fi
		display_alert "OCI proxy download failed, downloading from storage" "${read_ref} -> ${storage_ref}" "warn"
	fi
	oras_pull_artifact_file "${storage_ref}" "${target_dir}" "${target_fn}"
}

# Outer scope: oras_has_manifest (yes/no), oras_manifest_json (json) and oras_manifest_error
function oras_get_artifact_manifest() {
	declare image_full_oci="${1}" # Something like "ghcr.io/rpardini/armbian-git-shallow/kernel-git:latest"
	display_alert "Getting ORAS manifest" "ORAS manifest from ${image_full_oci}" "info"

	declare extra_params=()
	oras_add_param_plain_http
	oras_add_param_insecure

	oras_has_manifest="no"
	# Gotta capture the output & if it failed...
	# Capture stderr: a 404 (cache miss) is normal for fresh artifacts —
	# suppress oras's "Error response from registry: failed to fetch"
	# dump. The caller (artifacts-obtain.sh) already reports the miss
	# with a clean display_alert. Any OTHER error (auth, network) is
	# still printed so real problems aren't hidden.
	local oras_stderr_file
	oras_stderr_file=$(mktemp)
	oras_manifest_json="$(run_tool_oras manifest fetch "${extra_params[@]}" "${image_full_oci}" 2> "${oras_stderr_file}")" && oras_has_manifest="yes" || oras_has_manifest="no"
	local oras_stderr
	oras_stderr=$(< "${oras_stderr_file}")
	rm -f "${oras_stderr_file}"
	# Outer scope: oras_manifest_error is empty, "not_found" or "error".
	oras_manifest_error=""
	if [[ "${oras_has_manifest}" == "no" ]]; then
		oras_manifest_error="not_found"
		if [[ -n "${oras_stderr}" && "${oras_stderr}" != *"not found"* ]]; then
			oras_manifest_error="error"
			display_alert "ORAS manifest fetch error" "${oras_stderr}" "wrn"
		fi
	fi
	display_alert "oras_has_manifest after: ${oras_has_manifest}" "ORAS manifest yes/no" "debug"
	display_alert "oras_manifest_json after: ${oras_manifest_json}" "ORAS manifest json" "debug"

	# if it worked, parse some basic info using jq
	if [[ "${oras_has_manifest}" == "yes" ]]; then
		oras_manifest_description="$(echo "${oras_manifest_json}" | jq -r '.annotations."org.opencontainers.image.description"')"
		display_alert "oras_manifest_description: ${oras_manifest_description}" "ORAS oras_manifest_description" "debug"
	fi

	return 0
}

# oras pull is very hard to work with, since we don't determine the filename until after the download.
function oras_pull_artifact_file() {
	declare image_full_oci="${1}" # Something like "ghcr.io/rpardini/armbian-git-shallow/kernel-git:latest"
	declare target_dir="${2}"     # temporary directory we'll use for the download to workaround oras being maniac
	declare target_fn="${3}"

	# oras cannot resume: a transfer the server resets before it completes
	# starts over from zero on every retry. Try a resumable download first.
	if [[ "${ORAS_RESUMABLE_PULL:-yes}" == "yes" ]]; then
		declare -i resumable_rc=0
		oci_resumable_pull_file "${image_full_oci}" "${target_dir}" "${target_fn}" || resumable_rc=$?
		if [[ ${resumable_rc} -eq 0 ]]; then
			return 0
		elif [[ ${resumable_rc} -eq 2 ]]; then
			if [[ "${oras_pull_may_fail:-no}" == "yes" ]]; then
				return 1
			fi
			exit_with_error "Resumable download failed: ${image_full_oci}" "partial file kept in ${target_dir}; the next run resumes it"
		fi
		display_alert "Resumable download not possible, using oras pull" "${image_full_oci}" "debug"
	fi

	declare extra_params=()
	oras_add_param_plain_http
	oras_add_param_insecure

	declare full_temp_dir="${target_dir}/${target_fn}.oras.pull.tmp"
	declare full_tmp_file_path="${full_temp_dir}/${target_fn}"
	run_host_command_logged rm -rf "${full_temp_dir}" # never reuse output of an earlier attempt
	run_host_command_logged mkdir -p "${full_temp_dir}"

	# @TODO: this needs retries...
	pushd "${full_temp_dir}" &> /dev/null || exit_with_error "Failed to pushd to ${full_temp_dir} - ORAS download"
	declare oras_pull_ok="yes"
	retries="${oras_pull_retries:-3}" run_tool_oras pull "${extra_params[@]}" "${image_full_oci}" || oras_pull_ok="no"
	popd &> /dev/null || exit_with_error "Failed to popd - ORAS download"

	# sanity check; did we get the file we expected?
	if [[ "${oras_pull_ok}" != "yes" || ! -f "${full_tmp_file_path}" ]]; then
		# oras_pull_may_fail=yes: return 1 so the caller can try another source.
		if [[ "${oras_pull_may_fail:-no}" == "yes" ]]; then
			run_host_command_logged rm -rf "${full_temp_dir}"
			return 1
		fi
		exit_with_error "ORAS download failed: ${image_full_oci} - ORAS download"
		return 1
	fi

	# move the file to the target directory
	run_host_command_logged mv "${full_tmp_file_path}" "${target_dir}"

	# remove the temp directory
	run_host_command_logged rm -rf "${full_temp_dir}"
}

# oci_resumable_pull_file <image_full_oci> <target_dir> <target_fn>
#
# Download a single-file artifact straight from the registry with curl, keeping
# "<target_dir>/<target_fn>.partial" across attempts and across builds, so every
# attempt continues where the last one stopped (HTTP Range). The blob is checked
# against the manifest's size and sha256 digest before it is moved into place.
#
# Returns 0 on success; 1 when this path cannot be used at all (multi-file
# artifact, title mismatch, registry needing credentials...) so the caller falls
# back to oras pull; 2 when the download started but did not finish.
function oci_resumable_pull_file() {
	declare image_full_oci="${1}" target_dir="${2}" target_fn="${3}"

	declare extra_params=()
	oras_add_param_plain_http
	oras_add_param_insecure

	declare manifest_json layer_digest layer_size layer_title
	manifest_json="$(run_tool_oras manifest fetch "${extra_params[@]}" "${image_full_oci}" 2> /dev/null)" || return 1
	[[ "$(jq -r '.layers | length' <<< "${manifest_json}")" == "1" ]] || return 1
	layer_digest="$(jq -r '.layers[0].digest' <<< "${manifest_json}")"
	layer_size="$(jq -r '.layers[0].size' <<< "${manifest_json}")"
	layer_title="$(jq -r '.layers[0].annotations."org.opencontainers.image.title" // empty' <<< "${manifest_json}")"
	[[ "${layer_title}" == "${target_fn}" && "${layer_digest}" =~ ^sha256:[0-9a-f]{64}$ && "${layer_size}" =~ ^[0-9]+$ ]] || return 1

	declare registry="${image_full_oci%%/*}" repository="${image_full_oci#*/}" scheme="https"
	repository="${repository%@*}"
	repository="${repository%:*}"
	[[ "${image_full_oci}" == *":5000/"* ]] && scheme="http" # same rule as oras_add_param_plain_http
	declare blob_url="${scheme}://${registry}/v2/${repository}/blobs/${layer_digest}"

	declare -a curl_common=(--silent --show-error)
	[[ ${IS_A_RETRY} -gt 0 ]] && curl_common+=(--insecure) # same rule as oras_add_param_insecure

	declare partial_file="${target_dir}/${target_fn}.partial" header_file
	header_file="$(mktemp)" || return 1 # token stays out of the command line and the logs

	declare -i attempt max_attempts="${ORAS_RESUMABLE_PULL_ATTEMPTS:-10}" have_bytes=0 before=0 idle_attempts=0 started="no"
	for ((attempt = 1; attempt <= max_attempts; attempt++)); do
		have_bytes="$(stat -c %s "${partial_file}" 2> /dev/null || echo 0)"
		if [[ ${have_bytes} -gt ${layer_size} ]]; then
			rm -f "${partial_file}"
			have_bytes=0
		fi
		[[ ${have_bytes} -eq ${layer_size} ]] && break

		if ! oci_resumable_auth_header "${blob_url}" "${header_file}"; then
			rm -f "${header_file}"
			[[ "${started}" == "yes" ]] && return 2
			return 1
		fi

		display_alert "Downloading ${target_fn} (resumable)" "attempt ${attempt}/${max_attempts}, have $((have_bytes >> 20))/$((layer_size >> 20)) MiB" "info"
		before=${have_bytes}
		# --speed-limit/--speed-time turn a stalled transfer into a retry instead of a hang
		declare -i curl_rc=0
		curl "${curl_common[@]}" --fail --location --continue-at - --speed-limit 1024 --speed-time 60 \
			--header "@${header_file}" --output "${partial_file}" "${blob_url}" || curl_rc=$?
		if [[ ${curl_rc} -eq 33 ]]; then # server ignores Range: the partial file is useless
			display_alert "Server does not support resuming" "starting ${target_fn} over" "warn"
			rm -f "${partial_file}"
			before=0
		elif [[ ${curl_rc} -ne 0 ]]; then
			display_alert "Download interrupted, will resume" "curl exit code ${curl_rc}" "warn"
		fi

		have_bytes="$(stat -c %s "${partial_file}" 2> /dev/null || echo 0)"
		if [[ ${have_bytes} -gt ${before} ]]; then
			started="yes"
			idle_attempts=0
		else
			idle_attempts+=1
			if [[ ${idle_attempts} -ge 2 ]]; then
				break # two attempts in a row without a byte: not a transient reset
			fi
		fi
		[[ ${have_bytes} -lt ${layer_size} ]] && sleep 10
	done
	rm -f "${header_file}"

	have_bytes="$(stat -c %s "${partial_file}" 2> /dev/null || echo 0)"
	if [[ ${have_bytes} -ne ${layer_size} ]]; then
		[[ "${started}" == "yes" || ${have_bytes} -gt 0 ]] && return 2
		return 1
	fi

	display_alert "Verifying ${target_fn}" "${layer_digest}" "info"
	declare actual_digest
	actual_digest="sha256:$(sha256sum "${partial_file}" | cut -d ' ' -f 1)"
	if [[ "${actual_digest}" != "${layer_digest}" ]]; then
		display_alert "Digest mismatch, discarding ${target_fn}" "got ${actual_digest}" "warn"
		rm -f "${partial_file}"
		return 1
	fi

	run_host_command_logged mv "${partial_file}" "${target_dir}/${target_fn}"
	return 0
}

# oci_resumable_auth_header <blob_url> <header_file>: write the Authorization header the
# registry wants into header_file (empty if none). Only anonymous bearer tokens are
# handled; a registry that needs credentials returns 1, and oras (which reads them) is used.
function oci_resumable_auth_header() {
	declare blob_url="${1}" header_file="${2}"
	declare challenge realm service scope token
	: > "${header_file}"

	challenge="$(curl "${curl_common[@]}" --head "${blob_url}" -D - -o /dev/null | tr -d '\r' | grep -i '^www-authenticate:')"
	[[ -z "${challenge}" ]] && return 0 # no auth needed
	[[ "${challenge}" =~ [Bb]earer ]] || return 1

	[[ "${challenge}" =~ realm=\"([^\"]*)\" ]] && realm="${BASH_REMATCH[1]}"
	[[ "${challenge}" =~ service=\"([^\"]*)\" ]] && service="${BASH_REMATCH[1]}"
	[[ "${challenge}" =~ scope=\"([^\"]*)\" ]] && scope="${BASH_REMATCH[1]}"
	[[ -n "${realm}" ]] || return 1

	token="$(curl "${curl_common[@]}" --fail --get --data-urlencode "service=${service}" --data-urlencode "scope=${scope}" "${realm}" |
		jq -r '.token // .access_token // empty')"
	[[ -n "${token}" ]] || return 1
	echo "Authorization: Bearer ${token}" > "${header_file}"
}

function oras_add_param_plain_http() {
	# if image_full_oci contains ":5000/", add --plain-http; to make easy to run self-hosted registry
	if [[ "${image_full_oci}" == *":5000/"* ]]; then
		display_alert "Adding --plain-http to ORAS" "ORAS to insecure registry" "warn"
		extra_params+=("--plain-http")
	fi
}

function oras_add_param_insecure() {
	if [[ ${IS_A_RETRY} -gt 0 ]]; then
		display_alert "Retrying, adding --insecure to ORAS" "ORAS to insecure registry on retry" "warn"
		extra_params+=("--insecure")
	fi
}
